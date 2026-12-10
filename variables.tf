variable "name" {
  description = "Name of the vm. It is also its hostname"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.name))
    error_message = "The name is used as hostname: lowercase letters, digits and dashes, 63 characters at most."
  }
}

variable "power_state" {
  description = "State of the vm. Should be active, shutoff, paused or shelved_offloaded"
  type        = string
  default     = "active"

  validation {
    condition     = contains(["active", "shutoff", "paused", "shelved_offloaded"], var.power_state)
    error_message = "power_state should be active, shutoff, paused or shelved_offloaded."
  }
}

variable "flavor_id" {
  description = "ID of the vm's flavor"
  type        = string
}

variable "image_source" {
  description = "What the vm boots from: an image (image_id) or a volume that already exists (volume_id). Set one of the two"
  type = object({
    image_id  = optional(string, "")
    volume_id = optional(string, "")
  })

  validation {
    condition     = (var.image_source.image_id == "") != (var.image_source.volume_id == "")
    error_message = "You must provide either an image_id or a volume_id, but not both."
  }
}

variable "keypair_name" {
  description = "Name of the keypair that will be used by admins to ssh to the vm"
  type        = string
}

variable "network_port" {
  description = "Network port to assign to the vm. Should be of type openstack_networking_port_v2"
  type        = object({ id = string })
}

variable "metadata" {
  description = "Metadata key/value pairs to set on the vm, as openstack_compute_instance_v2 takes them. Changing them updates the vm in place"
  type        = map(string)
  default     = {}
}

variable "server_group" {
  description = "Server group to assign to the vm. Should be of type openstack_compute_servergroup_v2 or null if not used. Adding, changing or removing it replaces the vm"
  type        = object({ id = string })
  default     = null
}

variable "data_volume_ids" {
  description = "IDs of volumes that already exist, to attach when the vm is created. They are there on first boot and are not deleted with the vm. Changing the list replaces the vm"
  type        = list(string)
  default     = []
}

# A path rather than the password itself, so the password cannot be written in a .tf or .tfvars file.
# Absolute, so the file cannot sit next to the .tf files and be committed with them.
# Sensitive so that a password pasted here by mistake is not printed in the error.
# 72 is the most bcrypt takes, and a browser console types through the keyboard layout.
variable "console_password_file" {
  description = "Absolute path of a file holding the password of the console account, or empty for no such account. Keep the file outside the repository, see the README"
  type        = string
  default     = ""
  sensitive   = true

  validation {
    condition = var.console_password_file == "" || (
      (startswith(var.console_password_file, "/") || startswith(var.console_password_file, "~/")) &&
      can(regex("^[ -~]{20,72}$", trimspace(file(pathexpand(var.console_password_file)))))
    )
    error_message = "console_password_file must be an absolute path (or start with ~/) to a file outside the repository holding the console password: 20 to 72 printable ASCII characters. It takes the path of the file, not the password."
  }
}

variable "cloud_init_configurations" {
  description = "Cloud-init parts to add to the vm's user data. They are applied in order, after the module's own base part"
  type = list(object({
    filename     = string
    content      = string
    content_type = optional(string, "text/cloud-config")
  }))
  default = []
}
