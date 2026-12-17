variable "bucket_name" {
  type        = string
  description = "Nombre único del bucket privado que creará el stack."
  default     = "eventlog-archive"
  validation {
    condition     = can(regex("^[a-zA-Z0-9_-]{1,256}$", var.bucket_name))
    error_message = "Nombre de bucket inválido."
  }
}

data "oci_objectstorage_namespace" "demo" {
  compartment_id = var.compartment_ocid
}

resource "oci_objectstorage_bucket" "documents" {
  compartment_id = var.compartment_ocid
  namespace      = data.oci_objectstorage_namespace.demo.namespace
  name           = var.bucket_name
  access_type    = "NoPublicAccess"
  versioning     = "Enabled"
}

locals {
  invoice_bucket = oci_objectstorage_bucket.documents.name
}

resource "oci_identity_policy" "write_invoices" {
  compartment_id = var.compartment_ocid
  name           = "eventlog-fn-write-invoices"
  description    = "Only the document function can write invoice objects through this policy"
  statements = [
    "Allow any-user to {OBJECT_CREATE, OBJECT_OVERWRITE} in compartment id ${var.compartment_ocid} where all {request.principal.type='fnfunc', request.principal.id='${oci_functions_function.verify.id}', target.bucket.name='${local.invoice_bucket}', target.object.name='facturas/*'}"
  ]
}

output "bucket_name" { value = local.invoice_bucket }
