# About

This module provisions one vm on OpenStack.

It is meant to be the base of every server: the caller brings the network port, the flavor, the image and the cloud-init it wants, and the module makes a vm out of them.

# Usage

```hcl
resource "openstack_networking_port_v2" "web" {
  name               = "web"
  network_id         = var.network_id
  security_group_ids = [openstack_networking_secgroup_v2.web.id]
}

module "web" {
  source = "git::https://github.com/sadc-ops/terraform-openstack-custom-server.git?ref=v0.2.0"

  name         = "web"
  image_source = { image_id = var.image_id }
  flavor_id    = var.flavor_id
  keypair_name = "admin"
  network_port = openstack_networking_port_v2.web

  cloud_init_configurations = [
    {
      filename = "docker.cfg"
      content  = <<-EOF
        #cloud-config
        packages:
          - docker.io
        runcmd:
          - systemctl enable --now docker
      EOF
    }
  ]
}
```

Always set `security_group_ids` on the port. A port created without it lands in the project's `default` group, and nothing tells you.

## Input variables

- **name**: Name of the vm. It is also its hostname, so lowercase letters, digits and dashes only.
- **flavor_id**: ID of the vm's flavor.
- **image_source**: What the vm boots from. Set one of the two:
  - `image_id`: an image. The disk is the flavor's and goes away with the vm.
  - `volume_id`: a volume that already exists. It is not deleted with the vm.
- **keypair_name**: Name of the keypair that will be used by admins to ssh to the vm.
- **network_port**: Network port to assign to the vm. Should be of type `openstack_networking_port_v2`.
- **metadata**: Metadata key/value pairs to set on the vm, as `openstack_compute_instance_v2` takes them. The guest reads them from the metadata service. Changing them updates the vm in place. Defaults to none.
- **server_group**: Server group to assign to the vm. Should be of type `openstack_compute_servergroup_v2`. Adding, changing or removing it replaces the vm. Defaults to `null`.
- **data_volume_ids**: IDs of volumes that already exist, to attach when the vm is created. They are not deleted with the vm. Changing the list replaces the vm. Defaults to none. See "Data volumes".
- **cloud_init_configurations**: Cloud-init parts to add to the user data, applied in the order given. Each entry has:
  - `filename`: a name for the part, unique in the list.
  - `content`: the content of the part.
  - `content_type`: defaults to `text/cloud-config`. Use `text/x-shellscript` for a script.
- **console_account**: Whether the vm gets an emergency account named `console`, for the OpenStack console. The module generates its password. Turning it on or off replaces the vm. Defaults to `false`. See "Console account".
- **power_state**: `active`, `shutoff`, `paused` or `shelved_offloaded`. Defaults to `active`.

## Outputs

- **id**: ID of the vm.
- **console_user**: `console` when the account exists, `null` otherwise.
- **console_password**: Password of the console account, `null` when there is none. Sensitive.
- **ip**: IPv4 address of the vm on its network port.

# Things to know

## Cloud-init

The user data starts with a base part from the module: the hostname, ssh passwords off, and the image's default user (the one that receives the keypair). The caller's parts come after it, and each one is merged into what came before like this:

- a list (`users`, `packages`, `write_files`, `runcmd`...) is appended to the existing one;
- a map is merged key by key;
- a plain value that is already set is kept. The first part to set it wins, so no part turns ssh passwords back on by accident.

A part that wants something else can still carry its own `merge_how`, which takes precedence.

## What replaces the vm, and what does not

What the vm boots from, the keypair and the user data are only read on first boot, and changing them on a vm that exists is destructive. For a new keypair, new user data or another boot volume the provider destroys the vm and creates another one. For a new image it wipes the disk of the existing vm, and the plan shows that as an ordinary update.

So the module ignores those changes: a newer image upstream or an edited cloud-init template gives an empty plan. Any replacement does take the new values. To rebuild on purpose:

```sh
terraform apply -replace=module.web.openstack_compute_instance_v2.vm
```

The port is the caller's, so the new vm keeps its address.

The rest is not ignored:

- `name`, `metadata`, `power_state` and `flavor_id` update the vm in place. A new flavor is a resize, with a reboot, and a new name leaves the hostname, which is user data;
- `data_volume_ids`, `server_group` (nova only puts a vm in a group when it creates it), another `network_port`, and `image_source` going from an image to a volume or back replace the vm, and the plan says so. So does turning the console account on or off, or giving it a new password: see "Console account".

## Console account

When `console_account` is true, the base part also creates `console`: bash, a home directory, a password, and `sudo` that asks for it. It is meant for the OpenStack web or serial console, when ssh no longer gets you in.

It is kept off ssh twice: the base part turns ssh passwords off, and writes `/etc/ssh/sshd_config.d/05-console-user.conf` with `DenyUsers console`. cloud-init writes it before sshd first starts. The name is fixed for that reason: a configurable name could end up denying the image's default user.

The module generates the password: 32 letters and digits, because a browser console types through your keyboard layout. Nothing is chosen, so there is no password to get wrong or to commit. It is kept in the state and nowhere else. Give it an output of your own to read it:

```hcl
output "console_password" {
  value     = module.web.console_password
  sensitive = true
}
```

```sh
terraform output -raw console_password
```

The OpenStack web console often ignores paste, so the password may have to be typed. KeePassXC can type it for you with Auto-Type. At the time of writing (December 2026) that only works from Windows.

Whoever can read the state can read the password, so keep the state private. If the state is lost, so is the password, and the vm has to be rebuilt to get another one.

The user data gets a bcrypt hash of the password, never the password. The hash can be read from inside the vm, and the password behind it gives root through `su console`. It is generated once and kept, so a plan with nothing to do says "No changes".

The vm only reads its user data on first boot, so a password that changed in the state would never reach it. The module keeps the two together:

- turning `console_account` on or off replaces the vm, and the plan says so;
- a new password replaces the vm too, which makes this the way to change it: `terraform apply -replace='module.web.random_password.console[0]'`;
- rebuilding the vm keeps its password.

An apply that fails halfway does not separate them either: the old vm is deleted before anything about its password changes. What terraform cannot see is a password changed by hand on the vm (`passwd`, `chpasswd`): the one in the state then no longer works.

The image has to accept a bcrypt (`$2a$`) hash. Ubuntu and Debian do; log in once on the console of each new image to be sure.

## Data volumes

Create the volume next to the module call, not inside something you may destroy, and give it `prevent_destroy` if losing it would hurt. The module only attaches it. It does so in the request that creates the vm, as a block device that is never booted from, so the volume is there on first boot and cloud-init can format and mount it. It is not deleted with the vm, and a rebuilt vm starts with it again. The module shuts the vm down before deleting it, so what the guest had not yet written to the volume is flushed rather than lost.

```hcl
resource "openstack_blockstorage_volume_v3" "pgdata" {
  name = "web-pgdata"
  size = 50

  lifecycle {
    prevent_destroy = true
  }
}

module "web" {
  # ...
  data_volume_ids = [openstack_blockstorage_volume_v3.pgdata.id]
}
```

Device names (`/dev/vdb`...) depend on the order OpenStack attaches things in, so in the guest mount by filesystem label or UUID.

A block device cannot be added to a vm that exists, so any change to the list, its order included, replaces the vm. The plan says "must be replaced". To add a volume to a vm that is running without rebuilding it, leave `data_volume_ids` as it is and attach the volume from your own code, with the module's `id` output:

```hcl
resource "openstack_compute_volume_attach_v2" "backups" {
  instance_id = module.web.id
  volume_id   = openstack_blockstorage_volume_v3.backups.id
}
```

A volume attached this way arrives once the vm exists, after a rebuild too: it is not there when cloud-init runs on first boot, so format and mount it from whatever configures the vm afterwards. Deleting the resource detaches it. A volume goes in one place or the other, never both. To have it there on first boot, move its id to `data_volume_ids` and delete the attach resource: that apply rebuilds the vm with it.

# Tests

```sh
terraform init -backend=false && terraform test
```