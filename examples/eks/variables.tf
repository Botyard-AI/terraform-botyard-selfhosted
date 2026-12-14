variable "region" {
  description = "AWS region of the EKS cluster."
  type        = string
}

variable "cluster_name" {
  description = "Name of the existing EKS cluster."
  type        = string
}

variable "bot_name" {
  description = "Display name of the self-hosted bot. Botyard derives the bot's slug from it once, at creation."
  type        = string
  default     = "EKS Runtime"
}

variable "chart_version" {
  description = "Chart version to install. Workload identity needs a chart newer than 2.0.335."
  type        = string
}

variable "image_digest" {
  description = "Digest of the runtime image for chart_version, verified with cosign (see the module README). Null pulls by tag."
  type        = string
  default     = null
}

variable "storage_class" {
  description = "StorageClass for the state volume. Use an encrypted class. Null uses the cluster default."
  type        = string
  default     = null
}

variable "proxy_url" {
  description = "Credential-less egress proxy, http://HOST[:PORT], or null for direct egress."
  type        = string
  default     = null
}

variable "no_proxy" {
  description = "NO_PROXY for the runtime, when proxy_url is set."
  type        = string
  default     = ""
}

variable "proxy_port" {
  description = "The proxy's port, opened by the egress NetworkPolicy. Ignored without proxy_url."
  type        = number
  default     = 3128
}
