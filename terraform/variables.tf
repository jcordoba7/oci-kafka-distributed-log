variable "compartment_ocid" {
  description = "Compartimento"
  type        = string
}

variable "region" {
  description = "Región"
  type        = string
  default     = "sa-bogota-1"
}

variable "vm_ocpus" {
  description = "OCPU de la VM"
  type        = number
  default     = 1
  validation {
    condition     = floor(var.vm_ocpus) == var.vm_ocpus && var.vm_ocpus >= 1 && var.vm_ocpus <= 94
    error_message = "Introduce un entero entre 1 y 94."
  }
}

variable "vm_ram_gb" {
  description = "RAM de la VM (GB)"
  type        = number
  default     = 4
  validation {
    condition     = floor(var.vm_ram_gb) == var.vm_ram_gb && var.vm_ram_gb >= 1 && var.vm_ram_gb <= 1049
    error_message = "Introduce un entero entre 1 y 1049."
  }
}

variable "vm_disk_gb" {
  description = "Volumen de arranque (GB)"
  type        = number
  default     = 50
  validation {
    condition     = floor(var.vm_disk_gb) == var.vm_disk_gb && var.vm_disk_gb >= 50 && var.vm_disk_gb <= 32768
    error_message = "Introduce un entero entre 50 y 32768."
  }
}

variable "ssh_public_key" {
  description = "Clave pública SSH"
  type        = string
}

variable "brokers" {
  description = "Brokers (desde 3 se usa producción)"
  type        = number
  default     = 1
  validation {
    condition     = floor(var.brokers) == var.brokers && var.brokers >= 1 && var.brokers <= 30
    error_message = "Introduce un entero entre 1 y 30."
  }
}

variable "broker_ocpus" {
  description = "OCPU por broker"
  type        = number
  default     = 2
  validation {
    condition     = floor(var.broker_ocpus) == var.broker_ocpus && var.broker_ocpus >= 1 && var.broker_ocpus <= 32
    error_message = "Introduce un entero entre 1 y 32."
  }
}

variable "broker_disk_gb" {
  description = "Almacenamiento por broker (GB)"
  type        = number
  default     = 50
  validation {
    condition     = floor(var.broker_disk_gb) == var.broker_disk_gb && var.broker_disk_gb >= 50 && var.broker_disk_gb <= 16000
    error_message = "Introduce un entero entre 50 y 16000."
  }
}

variable "consumer_count" {
  description = "Número de instancias del grupo de consumo"
  type        = number
  default     = 3
  validation {
    condition     = contains([1, 2, 3], var.consumer_count)
    error_message = "Selecciona entre 1 y 3 consumidores para las tres particiones de events.v1."
  }
}

variable "ci_ocpus" {
  description = "OCPU por instancia"
  type        = number
  default     = 1
  validation {
    condition     = floor(var.ci_ocpus) == var.ci_ocpus && var.ci_ocpus >= 1 && var.ci_ocpus <= 8
    error_message = "Introduce un entero entre 1 y 8."
  }
}

variable "ci_ram_gb" {
  description = "RAM por instancia (GB)"
  type        = number
  default     = 8
  validation {
    condition     = floor(var.ci_ram_gb) == var.ci_ram_gb && var.ci_ram_gb >= 1 && var.ci_ram_gb <= 128
    error_message = "Introduce un entero entre 1 y 128."
  }
}

variable "consumer_secret_id" {
  description = "OCID del secreto de consumo en Vault"
  type        = string
  validation {
    condition     = startswith(var.consumer_secret_id, "ocid1.vaultsecret.")
    error_message = "Indica el OCID del secreto de consumo."
  }
}

variable "ocir_host" {
  type        = string
  description = "Host regional de OCIR sin protocolo ni ruta"
}

variable "resource_prefix" {
  type        = string
  description = "Prefijo común de los recursos del stack"
  default     = "eventlog"
  nullable    = false
  validation {
    condition     = can(regex("^[a-z][a-z0-9]{0,11}$", var.resource_prefix))
    error_message = "Usa de 1 a 12 letras minúsculas o números, empezando por una letra."
  }
}

variable "resource_suffix" {
  type        = string
  description = "Sufijo de organización. Vacío conserva los nombres sin sufijo."
  default     = "org"
  nullable    = false
  validation {
    condition     = can(regex("^[a-z0-9]{0,12}$", var.resource_suffix))
    error_message = "Usa hasta 12 letras minúsculas o números, sin guiones."
  }
}
