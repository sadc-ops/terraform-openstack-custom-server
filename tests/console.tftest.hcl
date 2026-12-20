# The console account, in a file and so a state of its own: the runs after the first share one vm.
# The vm ignores new user data, so what it holds in the state is what it was built with. A run
# compares that with the user data the password in the state gives now: equal means the vm has
# the hash of that password.

mock_provider "openstack" {}

variables {
  name         = "web1"
  flavor_id    = "flavor"
  image_source = { image_id = "image" }
  keypair_name = "keypair"
  network_port = { id = "port" }
}

run "no_console_account_by_default" {
  command = plan

  assert {
    condition     = output.console_user == null
    error_message = "the console account must be opt-in"
  }

  assert {
    condition     = output.console_password == null
    error_message = "no account, no password"
  }

  assert {
    condition     = !strcontains(data.cloudinit_config.user_data.part[0].content, "console")
    error_message = "nothing about the console account should be in the base part"
  }
}

# The runs below go together and stay in this order: each starts from the vm the one before left.
run "create_the_vm" {
  command = apply

  variables {
    console_account = true
  }

  assert {
    condition     = output.console_user == "console"
    error_message = "the account should be named console"
  }

  assert {
    condition     = [for u in yamldecode(nonsensitive(data.cloudinit_config.user_data.part[0].content)).users : try(u.name, u)] == ["default", "console"]
    error_message = "the image's default user, then the console account"
  }

  # a browser console types through the keyboard layout, and bcrypt takes 72 bytes at most
  assert {
    condition     = can(regex("^[A-Za-z0-9]{20,72}$", nonsensitive(output.console_password)))
    error_message = "the password should be 20 to 72 letters and digits"
  }

  assert {
    condition     = can(regex("^\\$2a\\$10\\$[./A-Za-z0-9]{53}$", one([for u in yamldecode(nonsensitive(data.cloudinit_config.user_data.part[0].content)).users : u.passwd if can(u.passwd)])))
    error_message = "the account should get a bcrypt hash of the password"
  }

  assert {
    condition     = !strcontains(nonsensitive(data.cloudinit_config.user_data.part[0].content), nonsensitive(output.console_password))
    error_message = "the password itself must never be in the user data"
  }

  assert {
    condition     = yamldecode(nonsensitive(data.cloudinit_config.user_data.part[0].content)).write_files[0].content == "DenyUsers console\n"
    error_message = "the console account must be denied in sshd"
  }

  assert {
    condition     = nonsensitive(output.console_password == random_password.console[0].result)
    error_message = "the output should be the generated password"
  }

  assert {
    condition = nonsensitive(
      strcontains(data.cloudinit_config.user_data.part[0].content, random_password.console[0].bcrypt_hash) &&
      openstack_compute_instance_v2.vm.user_data == data.cloudinit_config.user_data.rendered
    )
    error_message = "the vm was not built with the hash of the password in the state"
  }
}

# The hash is kept in the state, not computed again: a plan knows the user data, and it is the vm's.
run "a_plan_has_nothing_to_read_again" {
  command = plan

  variables {
    console_account = true
  }

  assert {
    condition     = openstack_compute_instance_v2.vm.user_data == data.cloudinit_config.user_data.rendered
    error_message = "with a console account the user data should be known at plan, and unchanged"
  }
}

# New user data, a newer image and another flavor: none of them is a reason for a new password.
run "a_later_apply_keeps_the_password_and_the_vm" {
  command = apply

  variables {
    console_account = true
    flavor_id       = "bigger"
    image_source    = { image_id = "newer-image" }
    cloud_init_configurations = [{
      filename = "late.cfg"
      content  = "#cloud-config\npackages:\n  - htop\n"
    }]
  }

  assert {
    condition     = nonsensitive(output.console_password == run.create_the_vm.console_password)
    error_message = "the password must not change from one apply to the next"
  }

  assert {
    condition     = output.id == run.create_the_vm.id
    error_message = "the console account must not replace the vm when nothing about it changed"
  }
}

# The vm ignores new user data, so a new password alone would leave the vm with the old one.
run "a_new_password_replaces_the_vm" {
  command = apply

  plan_options {
    replace = [random_password.console[0]]
  }

  variables {
    console_account = true
  }

  assert {
    condition     = nonsensitive(output.console_password != run.create_the_vm.console_password)
    error_message = "the password should have been generated again"
  }

  assert {
    condition     = output.id != run.create_the_vm.id
    error_message = "a new password must replace the vm"
  }

  assert {
    condition = nonsensitive(
      strcontains(data.cloudinit_config.user_data.part[0].content, random_password.console[0].bcrypt_hash) &&
      openstack_compute_instance_v2.vm.user_data == data.cloudinit_config.user_data.rendered
    )
    error_message = "the vm was not built with the hash of the password in the state"
  }
}

run "a_rebuilt_vm_keeps_the_password" {
  command = apply

  plan_options {
    replace = [openstack_compute_instance_v2.vm]
  }

  variables {
    console_account = true
  }

  assert {
    condition     = nonsensitive(output.console_password == run.a_new_password_replaces_the_vm.console_password)
    error_message = "rebuilding the vm must not change the password"
  }

  assert {
    condition     = output.id != run.a_new_password_replaces_the_vm.id
    error_message = "the vm should have been rebuilt"
  }

  assert {
    condition = nonsensitive(
      strcontains(data.cloudinit_config.user_data.part[0].content, random_password.console[0].bcrypt_hash) &&
      openstack_compute_instance_v2.vm.user_data == data.cloudinit_config.user_data.rendered
    )
    error_message = "the vm was not built with the hash of the password in the state"
  }
}

# Otherwise the vm would keep an account whose password is no longer anywhere.
run "turning_the_account_off_replaces_the_vm" {
  command = apply

  assert {
    condition     = output.console_password == null
    error_message = "no account, no password"
  }

  assert {
    condition     = output.id != run.a_rebuilt_vm_keeps_the_password.id
    error_message = "turning the account off must replace the vm"
  }

  assert {
    condition = (
      !strcontains(data.cloudinit_config.user_data.part[0].content, "console") &&
      openstack_compute_instance_v2.vm.user_data == data.cloudinit_config.user_data.rendered
    )
    error_message = "the vm still has a console account, and its password is no longer in the state"
  }
}

# Otherwise the state would hold a password for an account the vm does not have.
run "turning_the_account_on_replaces_the_vm" {
  command = apply

  variables {
    console_account = true
  }

  assert {
    condition     = output.id != run.turning_the_account_off_replaces_the_vm.id
    error_message = "turning the account on must replace the vm"
  }

  assert {
    condition = nonsensitive(
      strcontains(data.cloudinit_config.user_data.part[0].content, random_password.console[0].bcrypt_hash) &&
      openstack_compute_instance_v2.vm.user_data == data.cloudinit_config.user_data.rendered
    )
    error_message = "the vm was not built with the hash of the password in the state"
  }
}
