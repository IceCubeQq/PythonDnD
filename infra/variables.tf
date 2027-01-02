variable "cloud_id" {
  type = string
}
variable "folder_id" {
  type = string
}
variable "zone" {
  type    = string
  default = "ru-central1-d"
}
variable "prefix" {
  type    = string
  default = "dnd-demo"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.prefix))
    error_message = "Use lowercase letters, digits and hyphens."
  }
}
variable "bucket_name" {
  type        = string
  description = "Globally unique public-static-files bucket name."
}
variable "admin_cidr" {
  type        = string
  description = "Trusted administrator public IPv4 /32; never 0.0.0.0/0."
  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && endswith(var.admin_cidr, "/32")
    error_message = "An IPv4 /32 SSH source is required."
  }
}
variable "ssh_public_key" {
  type        = string
  description = "Public SSH key only. Never a private key."
  validation {
    condition     = can(regex("^ssh-(ed25519|rsa) ", var.ssh_public_key))
    error_message = "Supply an OpenSSH public key."
  }
}
variable "image_id" {
  type        = string
  description = "Yandex Ubuntu 24.04 LTS image ID in the selected zone."
}
variable "deploy_workload" {
  type    = bool
  default = false
}
variable "artifact_tag" {
  type        = string
  description = "Immutable version tag of both published images."
  default     = "demo-v1"
  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,79}$", var.artifact_tag)) && var.artifact_tag != "latest"
    error_message = "Use a versioned tag, not latest."
  }
}
