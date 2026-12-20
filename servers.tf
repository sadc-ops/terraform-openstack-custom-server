locals {
  # Fixed on purpose. The account is denied in sshd, so a name that happened to be the
  # image's default user would lock the admin out.
  console_user = "console"

  # What the vm boots from comes first, then the data volumes.
  block_devices = concat(
    # Once a vm has block devices, the provider only sends the image when it is one of them,
    # and nova refuses a vm that has nothing to boot from.
    var.image_source.image_id != "" && length(var.data_volume_ids) > 0 ? [{
      uuid                  = var.image_source.image_id
      source_type           = "image"
      destination_type      = "local"
      boot_index            = 0
      delete_on_termination = true
    }] : [],
    var.image_source.volume_id != "" ? [{
      uuid                  = var.image_source.volume_id
      source_type           = "volume"
      destination_type      = "volume"
      boot_index            = 0
      delete_on_termination = false
    }] : [],
    # -1: attached, never booted from
    [for id in var.data_volume_ids : {
      uuid                  = id
      source_type           = "volume"
      destination_type      = "volume"
      boot_index            = -1
      delete_on_termination = false
    }]
  )
}

# Letters and digits only: a browser console types through the keyboard layout.
resource "random_password" "console" {
  count = var.console_account ? 1 : 0

  length  = 32
  special = false

  # Generated once. Without this, editing the two lines above would give every vm that
  # exists a new password, and with it a rebuild (below).
  lifecycle {
    ignore_changes = all
  }
}

# The vm ignores new user data, so a new hash would never reach it, and the password in the
# state would no longer be the vm's. The vm is replaced when this is (replace_triggered_by).
# It stands between the two because creating or destroying the password would not trigger
# anything: only a change does, and turning the account on or off replaces this one.
# triggers_replace, not input: input is echoed in output, which prints the hash in the plan.
resource "terraform_data" "console_hash" {
  triggers_replace = one(random_password.console[*].bcrypt_hash)
}

data "cloudinit_config" "user_data" {
  gzip          = true
  base64_encode = true

  part {
    filename     = "base.cfg"
    content_type = "text/cloud-config"
    content = templatefile("${path.module}/files/user_data.yaml.tpl", {
      hostname     = var.name
      console_user = local.console_user
      console_hash = one(random_password.console[*].bcrypt_hash)
    })
  }

  dynamic "part" {
    for_each = var.cloud_init_configurations
    content {
      filename     = part.value.filename
      content_type = part.value.content_type
      content      = part.value.content

      # cloud-init's default is that a part replaces whatever the parts before it put under the
      # same key, so a second "users:" or "runcmd:" would wipe the first. With this, lists are
      # appended and a plain value keeps what the first part said.
      merge_type = "list(append)+dict(no_replace,recurse_list)+str()"
    }
  }
}

resource "openstack_compute_instance_v2" "vm" {
  name        = var.name
  power_state = var.power_state
  flavor_id   = var.flavor_id
  image_id    = var.image_source.image_id != "" ? var.image_source.image_id : null
  key_pair    = var.keypair_name
  user_data   = data.cloudinit_config.user_data.rendered
  metadata    = var.metadata

  # nova deletes with a hard power-off: writes still in the guest's cache never reach the data
  # volumes, which outlive the vm. Shut it down cleanly first.
  stop_before_destroy = true

  network {
    port = var.network_port.id
  }

  dynamic "block_device" {
    for_each = local.block_devices
    content {
      uuid                  = block_device.value.uuid
      source_type           = block_device.value.source_type
      destination_type      = block_device.value.destination_type
      boot_index            = block_device.value.boot_index
      delete_on_termination = block_device.value.delete_on_termination
    }
  }

  dynamic "scheduler_hints" {
    for_each = var.server_group != null ? [var.server_group] : []
    content {
      group = scheduler_hints.value.id
    }
  }

  # These are only read on first boot, and changing them on a vm that exists is destructive:
  # the provider recreates the vm for a new keypair or new user data, and wipes its disk in place
  # for a new image (the plan calls that one an update). A newer image upstream or an edited
  # template should not do that to a running server.
  # block_device[0] is what the vm boots from: the image a second time, or the boot volume.
  # To rebuild on purpose: terraform apply -replace=<module address>.openstack_compute_instance_v2.vm
  # The console password is the one part of the user data that is not ignored, see above.
  lifecycle {
    ignore_changes       = [user_data, image_id, key_pair, block_device[0].uuid]
    replace_triggered_by = [terraform_data.console_hash]
  }
}
