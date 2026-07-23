variable "region" {
  description = "AWS region"
  type        = string
  default     = "us-east-1"
}

variable "name_prefix" {
  description = "Prefix for resource names"
  type        = string
  default     = "blacksmith-ts-demo"
}

variable "vpc_cidr" {
  description = "CIDR block for the demo VPC"
  type        = string
  default     = "10.42.0.0/16"
}

variable "instance_type" {
  description = "Instance type for the demo target"
  type        = string
  default     = "t3.micro"
}

variable "target_hostname" {
  description = "Tailscale hostname for the target (MagicDNS name used by the workflow)"
  type        = string
  default     = "demo-target"
}

variable "tailscale_auth_key" {
  description = "Pre-authorized, non-ephemeral Tailscale auth key tagged tag:demo-target (tskey-auth-...)"
  type        = string
  sensitive   = true
}
