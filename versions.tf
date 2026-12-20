terraform {
  required_version = ">= 1.17"

  # Minimums only. Pin exact versions in the root module, through its .terraform.lock.hcl.
  required_providers {
    openstack = {
      source  = "terraform-provider-openstack/openstack"
      version = ">= 3.5.1"
    }
    cloudinit = {
      source  = "hashicorp/cloudinit"
      version = ">= 2.4.1"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.9.1"
    }
  }
}
