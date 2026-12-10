# The template's user= snippet replaces Proxmox's generated user data, which is
# where the hostname normally comes from. Metadata sets it instead.
resource "proxmox_virtual_environment_file" "meta_data" {
  content_type = "snippets"
  datastore_id = "local"
  node_name    = var.proxmox_node

  source_raw {
    file_name = "${var.vm_name}-meta.yml"
    data      = <<-EOF
      instance-id: ${var.vm_name}
      local-hostname: ${var.vm_name}
    EOF
  }
}

resource "proxmox_virtual_environment_vm" "vm" {
  name      = var.vm_name
  node_name = var.proxmox_node

  clone {
    vm_id = var.template_vm_id
  }

  initialization {
    datastore_id      = "local-lvm"
    interface         = "ide2"
    user_data_file_id = "local:snippets/semaphore-user.yml"
    meta_data_file_id = proxmox_virtual_environment_file.meta_data.id

    ip_config {
      ipv4 {
        address = var.vm_ip
        gateway = var.vm_ip == "dhcp" ? null : var.vm_gateway
      }
    }
  }

  cpu {
    cores = var.cpu_cores
    type  = "x86-64-v3"
  }

  memory {
    dedicated = var.memory
  }

  started = true
}
