variable "name" {
  type        = string
  description = "Environment name. Used in resource names and tags."

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{0,31}$", var.name))
    error_message = "name must start with a lowercase letter or digit, then use lowercase letters, digits, or hyphens. Maximum 32 characters."
  }
}

variable "size" {
  type        = string
  description = "Droplet size slug."
  default     = "s-4vcpu-8gb"
}

variable "region" {
  type        = string
  description = "Droplet region slug."
  default     = "sfo3"
}

variable "domain" {
  type        = string
  description = "DNS domain in the DigitalOcean account. The registry host is created below it."
}

variable "ssh_public_key" {
  type        = string
  description = "SSH public key that gets access to the Droplet."
}

variable "ssh_private_key_path" {
  type        = string
  description = "Path to the SSH private key that matches ssh_public_key."
}
