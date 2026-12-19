module corpus;

__gshared immutable char[] KAT_HCL = `
variable "env" {
  default = "prod"
}

variable "cidrs" {
  default = [
    { name = "web", cidr = "10.0.1.0/24", public = true, tier = "frontend" },
    { name = "api", cidr = "10.0.2.0/24", public = false, tier = "backend" },
    { name = "db",  cidr = "10.0.3.0/24", public = false, tier = "backend" }
  ]
}

locals {
  public_names = [for s in var.cidrs : upper(s.name) if s.public]
  by_tier      = {for s in var.cidrs : s.tier => s.cidr...}
  all_cidrs    = var.cidrs[*].cidr
  banner       = <<-EOT
      env=${var.env}
      %{for c in local.all_cidrs}cidr=${c}
      %{endfor}
      EOT
}

resource "aws_security_group" "app" {
  name = "app-${var.env}"
  dynamic "ingress" {
    for_each = [80, 443]
    content {
      from_port = ingress.value
      to_port   = ingress.value
      protocol  = "tcp"
    }
  }
}

output "summary" {
  value = join(",", local.public_names)
}
`;

__gshared immutable char[] TERRAFORM_CORPUS = `
terraform {
  required_version = ">= 1.6.0"
}

variable "region" {
  default = "us-west-2"
}

variable "env" {
  default = "staging"
}

variable "base_tags" {
  default = {
    managed_by = "terraform"
    team       = "platform"
  }
}

variable "services" {
  default = [
    { name = "gateway", port = 8443, replicas = 3, tier = "edge",   enable_tls = true },
    { name = "auth",    port = 8081, replicas = 2, tier = "core",   enable_tls = true },
    { name = "ledger",  port = 9090, replicas = 4, tier = "core",   enable_tls = true },
    { name = "ingest",  port = 7070, replicas = 6, tier = "worker", enable_tls = false },
    { name = "export",  port = 7075, replicas = 1, tier = "worker", enable_tls = false }
  ]
}

locals {
  name_prefix   = "${var.env}-${var.region}"
  service_names = var.services[*].name
  service_ports = [for s in var.services : s.port + 1000 if s.replicas >= 2]
  tier_groups   = {for idx, s in var.services : s.tier => s.name...}
  port_map      = {for s in var.services : upper(s.name) => s.port * 2 if s.enable_tls}
  merged_tags   = merge(var.base_tags, {
    environment = var.env
    region      = var.region
    count       = length(var.services)
  })
  iam_policy = <<-POLICY
    {
      "Version": "2012-10-17",
      "Statement": [
        %{for s in var.services}
        {"Sid": "Allow${upper(s.name)}", "Resource": "arn:aws:ecs:${var.region}:*:service/${local.name_prefix}-${s.name}", "Port": ${s.port}},
        %{endfor}
      ]
    }
    POLICY
  total_weight = (length(local.service_names) * 10) + (length(local.service_ports) > 3 ? 42 : 7)
}

resource "aws_vpc" "main" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_hostnames = true
  tags                 = local.merged_tags
}

resource "aws_ecs_cluster" "core" {
  name = "${local.name_prefix}-cluster"
  setting {
    name  = "containerInsights"
    value = var.env == "prod" ? "enabled" : "disabled"
  }
  dynamic "service_rule" {
    for_each = var.services
    content {
      service_name = "${local.name_prefix}-${service_rule.value.name}"
      target_port  = service_rule.value.port
      tls_enabled  = service_rule.value.enable_tls
      label        = lookup(local.port_map, upper(service_rule.value.name), 0)
    }
  }
}

data "aws_iam_policy_document" "task_exec" {
  statement {
    effect  = "Allow"
    actions = ["ecr:GetAuthorizationToken", "logs:PutLogEvents"]
  }
}

output "cluster_name" {
  value = aws_ecs_cluster.core.name
}

output "tls_ports" {
  value = values(local.port_map)
}

output "policy_json" {
  value = local.iam_policy
}
`;
