variable "proxmox_api_host" {
  type = string
}

variable "proxmox_api_user" {
  type = string
}

variable "proxmox_api_token_id" {
  type = string
}

variable "proxmox_api_token_secret" {
  type      = string
  sensitive = true
}

variable "proxmox_node" {
  type    = string
  default = "pve00"
}


variable "template_vm_id" {
  type    = number
  default = 998
}

variable "vm_name" {
  type = string
}

variable "cpu_cores" {
  type    = number
  default = 1
}

variable "memory" {
  type    = number
  default = 2048
}

variable "vm_ip" {
  type        = string
  default     = "dhcp"
  description = "IPv4 address with prefix, such as 192.168.4.50/24, or dhcp."

  validation {
    condition     = var.vm_ip == "dhcp" || can(cidrhost(var.vm_ip, 0))
    error_message = "vm_ip must be dhcp or an address with a prefix, such as 192.168.4.50/24."
  }
}

variable "vm_gateway" {
  type        = string
  default     = "192.168.4.1"
  description = "IPv4 gateway. Ignored when vm_ip is dhcp."
}
