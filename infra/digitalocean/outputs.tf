output "ip" {
  description = "Public IPv4 address of the Droplet."
  value       = digitalocean_droplet.vm.ipv4_address
}

output "ssh_user" {
  description = "SSH user for the Droplet."
  value       = "root"
}

output "registry_host" {
  description = "DNS name of the image registry."
  value       = local.registry_host
}

output "vm_id" {
  description = "Droplet id. The wrapper stores it in its records."
  value       = digitalocean_droplet.vm.id
}
