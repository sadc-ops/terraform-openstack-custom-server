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
  source = "git::https://github.com/sadc-ops/terraform-openstack-custom-server.git?ref=v1.0.0"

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
- **console_password_file**: Absolute path of a file holding the password of an emergency account named `console`, for the OpenStack console. Defaults to empty, which means no account. See "Console account".
- **power_state**: `active`, `shutoff`, `paused` or `shelved_offloaded`. Defaults to `active`.

## Outputs

- **id**: ID of the vm.
- **console_user**: `console` when the account exists, `null` otherwise.
- **ip**: IPv4 address of the vm on its network port.

# Things to know

## Cloud-init

The user data starts with a base part from the module: the hostname, ssh passwords off, and the image's default user (the one that receives the keypair). The caller's parts come after it, and each one is merged into what came before like this:

- a list (`users`, `packages`, `write_files`, `runcmd`...) is appended to the existing one;
- a map is merged key by key;
- a plain value that is already set is kept. The first part to set it wins, so no part can turn ssh passwords back on.

A part that wants something else can still carry its own `merge_how`, which takes precedence.

## What does not rebuild the vm

What the vm boots from, the keypair and the user data are only read on first boot, and changing them on a vm that exists is destructive. For a new keypair, new user data or another boot volume the provider destroys the vm and creates another one. For a new image it wipes the disk of the existing vm, and the plan shows that as an ordinary update.

So the module ignores later changes to the three of them: a newer image upstream or an edited cloud-init template gives an empty plan. To rebuild on purpose, which does take the new values:

```sh
terraform apply -replace=module.web.openstack_compute_instance_v2.vm
```

The port is the caller's, so the new vm keeps its address. A new flavor is not ignored: it resizes the vm in place, with a reboot. Neither are the data volumes: changing `data_volume_ids` replaces the vm, and the plan says so. Nor is the server group: nova only puts a vm in a group when it creates it, so adding, changing or removing `server_group` replaces the vm too.

## Console account

When `console_password_file` is set, the base part also creates `console`: bash, a home directory, the password, and `sudo` that asks for it. It is meant for the OpenStack web or serial console, when ssh no longer gets you in.

It is kept off ssh twice: the base part turns ssh passwords off, and writes `/etc/ssh/sshd_config.d/05-console-user.conf` with `DenyUsers console`. cloud-init writes it before sshd first starts. The name is fixed for that reason: a configurable name could end up denying the image's default user.

Generate the password outside terraform and write it to a file outside the repository. The module takes the path of that file, never the password itself, so the password cannot end up written in a `.tf` or `.tfvars` file. The path must be absolute or start with `~/`, so the file cannot sit next to the `.tf` files either. The password must be 20 to 72 printable ASCII characters: 72 is the most bcrypt takes, and a browser console types through your keyboard layout. A password given instead of a path, a relative path, a missing file and a password outside those limits all fail at plan time.

The user data gets a bcrypt hash of the password, never the password, and the password reaches neither the state nor a saved plan. The hash can be read from inside the vm and from the state, and the password behind it gives root through `su console`, so use a long random password, never a chosen one.

bcrypt picks a new salt on every run, so with a console account the user data is only known at apply. Every plan reads it again ("will be read during apply") and none says "No changes". The vm is not touched, see "What does not rebuild the vm".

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