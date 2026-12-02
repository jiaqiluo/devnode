provider "digitalocean" {}

resource "random_id" "registry" {
  byte_length = 6
}

locals {
  resource_name = "devnode-${var.name}-${random_id.registry.hex}"
  registry_host = "${random_id.registry.hex}.${var.domain}"
  remote_dir    = "/opt/devnode/remote"
  state_dir     = "/var/lib/devnode"
  args_path     = "/var/lib/devnode/args.json"

  args_json = jsonencode({
    registry_host = local.registry_host
  })
}

resource "digitalocean_ssh_key" "devnode" {
  name       = local.resource_name
  public_key = var.ssh_public_key
}

resource "digitalocean_droplet" "vm" {
  name     = local.resource_name
  image    = "ubuntu-24-04-x64"
  region   = var.region
  size     = var.size
  tags     = ["devnode", "devnode-${var.name}"]
  ssh_keys = [digitalocean_ssh_key.devnode.id]
}

resource "digitalocean_record" "registry" {
  domain = var.domain
  type   = "A"
  name   = random_id.registry.hex
  value  = digitalocean_droplet.vm.ipv4_address
  ttl    = 60
}

resource "terraform_data" "bootstrap" {
  triggers_replace = [digitalocean_droplet.vm.id]
  depends_on       = [digitalocean_record.registry]

  connection {
    type        = "ssh"
    host        = digitalocean_droplet.vm.ipv4_address
    user        = "root"
    private_key = file(var.ssh_private_key_path)
  }

  provisioner "remote-exec" {
    # One command: inline lines run in turn, and a failed line does not stop the script.
    inline = [
      "(cloud-init status --wait || true) && install -d -m 0700 ${local.state_dir} && install -d -m 0755 ${local.remote_dir}",
    ]
  }

  provisioner "file" {
    source      = "${path.module}/../../remote/"
    destination = local.remote_dir
  }

  provisioner "file" {
    content     = local.args_json
    destination = local.args_path
  }

  provisioner "remote-exec" {
    inline = [
      "chmod 600 ${local.args_path} && bash ${local.remote_dir}/bootstrap.sh ${local.args_path}",
    ]
  }
}
