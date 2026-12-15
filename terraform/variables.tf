variable "region" {
  type    = string
  default = "ap-south-1"
}

variable "environment" {
  type = string
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "environment must be staging or production."
  }
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "log_retention_days" {
  type    = number
  default = 7
}

variable "image_repo" {
  type    = string
  default = "ghcr.io/mujtahid3996/devops-careguide"
}

variable "image_tag" {
  type    = string
  default = "1.0.0"
}

variable "github_repo" {
  type    = string
  default = "mujtahid3996/DevOps_CareGuide"
}

variable "create_oidc_provider" {
  description = "Set false if the account already has the GitHub OIDC provider"
  type        = bool
  default     = true
}

variable "github_repo_immutable" {
  description = "owner@id/repo@id form of the repo, used by the new GitHub OIDC subject claim"
  type        = string
  default     = ""
}
