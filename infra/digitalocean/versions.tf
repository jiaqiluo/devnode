terraform {
  required_version = ">= 1.6"

  # devnode sets the state path with init -backend-config=path=<file>.
  backend "local" {}

  required_providers {
    digitalocean = {
      source  = "digitalocean/digitalocean"
      version = "~> 2.109"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }
}
