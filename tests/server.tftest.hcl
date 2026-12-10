# terraform init -backend=false && terraform test   (terraform 1.7+)
# openstack is mocked, nothing gets created.

mock_provider "openstack" {}

variables {
  name         = "web1"
  flavor_id    = "flavor"
  image_source = { image_id = "image" }
  keypair_name = "keypair"
  network_port = { id = "port" }
}

run "boots_from_an_image" {
  command = plan

  assert {
    condition     = openstack_compute_instance_v2.vm.image_id == "image"
    error_message = "the image should end up on the vm"
  }

  assert {
    condition     = length(openstack_compute_instance_v2.vm.block_device) == 0
    error_message = "no block device expected when booting from an image"
  }
}

run "boots_from_a_volume" {
  command = plan

  variables {
    image_source = { volume_id = "volume" }
  }

  assert {
    condition     = length(openstack_compute_instance_v2.vm.block_device) == 1
    error_message = "the boot volume should be the only block device"
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.block_device[0].uuid == "volume"
    error_message = "wrong boot volume"
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.block_device[0].boot_index == 0
    error_message = "the volume should be the boot device"
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.block_device[0].delete_on_termination == false
    error_message = "a boot volume given by the caller must survive the vm"
  }
}

run "accepts_an_empty_string_for_the_unused_source" {
  command = plan

  variables {
    image_source = { image_id = "image", volume_id = "" }
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.image_id == "image"
    error_message = "the image should end up on the vm"
  }
}

run "rejects_an_image_and_a_volume" {
  command = plan

  variables {
    image_source = { image_id = "image", volume_id = "volume" }
  }

  expect_failures = [var.image_source]
}

run "rejects_no_boot_source" {
  command = plan

  variables {
    image_source = {}
  }

  expect_failures = [var.image_source]
}

run "rejects_a_name_that_is_not_a_hostname" {
  command = plan

  variables {
    name = "Prod_DB"
  }

  expect_failures = [var.name]
}

run "rejects_an_unknown_power_state" {
  command = plan

  variables {
    power_state = "stopped"
  }

  expect_failures = [var.power_state]
}

run "no_server_group_by_default" {
  command = plan

  assert {
    condition     = length(openstack_compute_instance_v2.vm.scheduler_hints) == 0
    error_message = "no scheduler hint expected without a server group"
  }
}

run "joins_a_server_group" {
  command = plan

  variables {
    server_group = { id = "group" }
  }

  assert {
    condition     = one(openstack_compute_instance_v2.vm.scheduler_hints).group == "group"
    error_message = "the server group should be passed as a scheduler hint"
  }
}

run "sets_the_metadata" {
  command = plan

  variables {
    metadata = { role = "web", env = "prod" }
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.metadata == tomap({ role = "web", env = "prod" })
    error_message = "the metadata should end up on the vm"
  }
}

run "data_volumes_are_block_devices" {
  command = plan

  variables {
    data_volume_ids = ["volume-1", "volume-2"]
  }

  assert {
    condition     = [for d in openstack_compute_instance_v2.vm.block_device : d.uuid] == ["image", "volume-1", "volume-2"]
    error_message = "the image, then one block device per data volume, in the order given"
  }

  # without it the provider leaves the image out and nova has nothing to boot from
  assert {
    condition = (
      openstack_compute_instance_v2.vm.block_device[0].source_type == "image" &&
      openstack_compute_instance_v2.vm.block_device[0].destination_type == "local" &&
      openstack_compute_instance_v2.vm.block_device[0].boot_index == 0
    )
    error_message = "the image should be listed as the boot device"
  }

  assert {
    condition     = [for d in openstack_compute_instance_v2.vm.block_device : d.boot_index if d.source_type == "volume"] == [-1, -1]
    error_message = "a data volume is never booted from"
  }

  assert {
    condition     = alltrue([for d in openstack_compute_instance_v2.vm.block_device : !d.delete_on_termination if d.source_type == "volume"])
    error_message = "a data volume must survive the vm"
  }
}

run "data_volumes_come_after_a_boot_volume" {
  command = plan

  variables {
    image_source    = { volume_id = "volume" }
    data_volume_ids = ["volume-1"]
  }

  assert {
    condition     = [for d in openstack_compute_instance_v2.vm.block_device : d.uuid] == ["volume", "volume-1"]
    error_message = "the boot volume, then the data volume, and no image"
  }

  assert {
    condition     = [for d in openstack_compute_instance_v2.vm.block_device : d.boot_index] == [0, -1]
    error_message = "only the boot volume is booted from"
  }
}

run "user_data_starts_with_the_base_part" {
  command = plan

  assert {
    condition     = length(data.cloudinit_config.user_data.part) == 1
    error_message = "only the base part expected when the caller adds nothing"
  }

  assert {
    condition     = strcontains(data.cloudinit_config.user_data.part[0].content, "hostname: web1")
    error_message = "the vm name should be set as hostname"
  }

  assert {
    condition     = strcontains(data.cloudinit_config.user_data.part[0].content, "ssh_pwauth: false")
    error_message = "ssh passwords should be off in the base part"
  }
}

run "user_data_carries_the_caller_parts" {
  command = plan

  variables {
    cloud_init_configurations = [
      {
        filename = "tools.cfg"
        content  = "#cloud-config\npackages:\n  - htop\n"
      },
      {
        filename     = "hello.sh"
        content_type = "text/x-shellscript"
        content      = "#!/bin/sh\necho hello\n"
      },
    ]
  }

  assert {
    condition     = [for p in data.cloudinit_config.user_data.part : p.filename] == ["base.cfg", "tools.cfg", "hello.sh"]
    error_message = "the base part comes first, then the caller's parts in the order given"
  }

  assert {
    condition     = data.cloudinit_config.user_data.part[1].content_type == "text/cloud-config"
    error_message = "a part is cloud-config unless the caller says otherwise"
  }

  assert {
    condition     = data.cloudinit_config.user_data.part[2].content_type == "text/x-shellscript"
    error_message = "the content type given by the caller should be kept"
  }

  # without it a later part replaces the lists of the earlier ones
  assert {
    condition     = data.cloudinit_config.user_data.part[1].merge_type == "list(append)+dict(no_replace,recurse_list)+str()"
    error_message = "caller parts should be merged by appending"
  }
}

# The four runs below go together and stay last: the other three need the vm of the first.
run "create_the_vm" {
  command = apply

  variables {
    data_volume_ids = ["volume-1"]
  }
}

run "first_boot_inputs_do_not_touch_a_vm_that_exists" {
  command = plan

  variables {
    image_source    = { image_id = "newer-image" }
    keypair_name    = "other-keypair"
    data_volume_ids = ["volume-1"]
    cloud_init_configurations = [{
      filename = "late.cfg"
      content  = "#cloud-config\npackages:\n  - htop\n"
    }]
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.image_id == "image"
    error_message = "a new image must not put the existing vm in the plan"
  }

  # with data volumes the image is a block device too, and a changed block device recreates the vm
  assert {
    condition     = openstack_compute_instance_v2.vm.block_device[0].uuid == "image"
    error_message = "a new image must not put the existing vm in the plan through its block devices"
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.key_pair == "keypair"
    error_message = "a new keypair must not put the existing vm in the plan"
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.user_data != data.cloudinit_config.user_data.rendered
    error_message = "new user data must not put the existing vm in the plan"
  }
}

# The real provider replaces the vm for a changed block device. The mock plans every change in
# place, so this only shows that the new volume is planned and the image next to it is not.
run "a_changed_volume_list_is_not_ignored" {
  command = plan

  variables {
    image_source    = { image_id = "newer-image" }
    data_volume_ids = ["volume-1", "volume-2"]
  }

  assert {
    condition     = [for d in openstack_compute_instance_v2.vm.block_device : d.uuid] == ["image", "volume-1", "volume-2"]
    error_message = "the new volume should be in the plan, and the newer image should not"
  }
}

run "a_rebuild_on_purpose_takes_the_new_inputs" {
  command = plan

  plan_options {
    replace = [openstack_compute_instance_v2.vm]
  }

  variables {
    image_source    = { image_id = "newer-image" }
    keypair_name    = "other-keypair"
    data_volume_ids = ["volume-1", "volume-2"]
    cloud_init_configurations = [{
      filename = "late.cfg"
      content  = "#cloud-config\npackages:\n  - htop\n"
    }]
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.image_id == "newer-image"
    error_message = "a rebuild should boot the new image"
  }

  assert {
    condition     = [for d in openstack_compute_instance_v2.vm.block_device : d.uuid] == ["newer-image", "volume-1", "volume-2"]
    error_message = "a rebuild should take the new image and the new volumes"
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.key_pair == "other-keypair"
    error_message = "a rebuild should take the new keypair"
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.user_data == data.cloudinit_config.user_data.rendered
    error_message = "a rebuild should take the new user data"
  }
}
