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

variable "console_account" {
  description = "Whether the vm gets an emergency account named console, for the OpenStack console. The module generates its password, see the README. Turning it on or off replaces the vm"
  type        = bool
  default     = false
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
