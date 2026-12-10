terraform {
  required_version = ">= 1.3"

  # Minimums only. Pin exact versions in the root module, through its .terraform.lock.hcl.
  required_providers {
    openstack = {
      source  = "terraform-provider-openstack/openstack"
      version = ">= 3.4.0"
    }
    cloudinit = {
      source  = "hashicorp/cloudinit"
      version = ">= 2.4.1"
    }
  }
}
