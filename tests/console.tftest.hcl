# The console account, in a file and so a state of its own: the run that reads the user data
# has to apply, because bcrypt only runs at apply.
# The files in tests/console end with a newline, as an editor leaves them.

mock_provider "openstack" {}

variables {
  name         = "web1"
  flavor_id    = "flavor"
  image_source = { image_id = "image" }
  keypair_name = "keypair"
  network_port = { id = "port" }
}

# Also shows the user data is known at plan without the account, so a plan can say "No changes".
run "no_console_account_by_default" {
  command = plan

  assert {
    condition     = output.console_user == null
    error_message = "the console account must be opt-in"
  }

  assert {
    condition     = !strcontains(data.cloudinit_config.user_data.part[0].content, "console")
    error_message = "nothing about the console account should be in the base part"
  }
}

run "rejects_a_password_given_instead_of_a_path" {
  command = plan

  variables {
    console_password_file = "not a secret, only the module tests use it"
  }

  expect_failures = [var.console_password_file]
}

# a relative path is how a password file ends up committed next to the .tf files
run "rejects_a_relative_path" {
  command = plan

  variables {
    console_password_file = "tests/console/ok.password"
  }

  expect_failures = [var.console_password_file]
}

run "rejects_a_missing_file" {
  command = plan

  variables {
    console_password_file = abspath("tests/console/missing.password")
  }

  expect_failures = [var.console_password_file]
}

run "rejects_a_short_password" {
  command = plan

  variables {
    console_password_file = abspath("tests/console/short.password")
  }

  expect_failures = [var.console_password_file]
}

# bcrypt takes 72 bytes at most
run "rejects_a_password_longer_than_bcrypt_takes" {
  command = plan

  variables {
    console_password_file = abspath("tests/console/long.password")
  }

  expect_failures = [var.console_password_file]
}

# a browser console types through the keyboard layout
run "rejects_a_non_ascii_password" {
  command = plan

  variables {
    console_password_file = abspath("tests/console/non-ascii.password")
  }

  expect_failures = [var.console_password_file]
}

# left over from when the module took a sha-512 hash
run "rejects_a_hash_file" {
  command = plan

  variables {
    console_password_file = abspath("tests/console/old.hash")
  }

  expect_failures = [var.console_password_file]
}

run "console_account_when_a_password_file_is_given" {
  command = apply

  variables {
    console_password_file = abspath("tests/console/ok.password")
  }

  assert {
    condition     = output.console_user == "console"
    error_message = "the account should be named console"
  }

  assert {
    condition     = [for u in yamldecode(nonsensitive(data.cloudinit_config.user_data.part[0].content)).users : try(u.name, u)] == ["default", "console"]
    error_message = "the image's default user, then the console account"
  }

  assert {
    condition     = can(regex("^\\$2a\\$10\\$[./A-Za-z0-9]{53}$", one([for u in yamldecode(nonsensitive(data.cloudinit_config.user_data.part[0].content)).users : u.passwd if can(u.passwd)])))
    error_message = "the account should get a bcrypt hash of the password"
  }

  # The check at plan time trims the file on its own, so only this sees a hash of the password plus newline.
  assert {
    condition     = nonsensitive(local.console_password) == "not a secret, only the module tests use it"
    error_message = "the password should be read without the file's newline"
  }

  assert {
    condition     = !strcontains(nonsensitive(data.cloudinit_config.user_data.part[0].content), "not a secret")
    error_message = "the password itself must never be in the user data"
  }

  assert {
    condition     = yamldecode(nonsensitive(data.cloudinit_config.user_data.part[0].content)).write_files[0].content == "DenyUsers console\n"
    error_message = "the console account must be denied in sshd"
  }
}
