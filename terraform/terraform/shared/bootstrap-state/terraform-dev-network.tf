locals {
  ci_dev_network_create = [
    "AllocateAddress", "CreateInternetGateway", "CreateNatGateway", "CreateRouteTable",
    "CreateSecurityGroup", "CreateSubnet", "CreateVpc", "CreateVpcEndpoint",
  ]
  ci_dev_network_resource_types = [
    "elastic-ip", "internet-gateway", "natgateway", "route-table", "security-group",
    "security-group-rule", "subnet", "vpc", "vpc-endpoint",
  ]
  ci_dev_network_arns = [for resource_type in local.ci_dev_network_resource_types : "${local.ci_dev_ec2}:${resource_type}/*"]

  ci_dev_network_statements = [
    {
      Sid       = "CreateTaggedNetworkResources"
      Effect    = "Allow"
      Action    = [for action in local.ci_dev_network_create : "ec2:${action}"]
      Resource  = local.ci_dev_network_arns
      Condition = local.ci_dev_request_tag
    },
    {
      Sid       = "UseExistingDevNetworkResources"
      Effect    = "Allow"
      Action    = [for action in ["CreateNatGateway", "CreateRouteTable", "CreateSecurityGroup", "CreateSubnet", "CreateVpcEndpoint"] : "ec2:${action}"]
      Resource  = local.ci_dev_network_arns
      Condition = local.ci_dev_resource_tag
    },
    {
      Sid      = "TagOnCreate"
      Effect   = "Allow"
      Action   = "ec2:CreateTags"
      Resource = concat(local.ci_dev_network_arns, [for resource_type in ["instance", "network-interface", "volume"] : "${local.ci_dev_ec2}:${resource_type}/*"])
      Condition = {
        StringEquals = {
          "aws:RequestTag/Environment" = local.ci_apply_environment
          "ec2:CreateAction" = concat(local.ci_dev_network_create, [
            "AuthorizeSecurityGroupIngress", "AuthorizeSecurityGroupEgress", "RunInstances",
          ])
        }
      }
    },
    {
      Sid       = "CreateTaggedSecurityGroupRules"
      Effect    = "Allow"
      Action    = ["ec2:AuthorizeSecurityGroupIngress", "ec2:AuthorizeSecurityGroupEgress"]
      Resource  = "${local.ci_dev_ec2}:security-group-rule/*"
      Condition = local.ci_dev_request_tag
    },
    {
      Sid    = "ManageDevNetworkResources"
      Effect = "Allow"
      Action = [
        "ec2:AssociateRouteTable", "ec2:ReplaceRouteTableAssociation", "ec2:DisassociateRouteTable",
        "ec2:AttachInternetGateway", "ec2:DetachInternetGateway", "ec2:DeleteInternetGateway",
        "ec2:AuthorizeSecurityGroupIngress", "ec2:AuthorizeSecurityGroupEgress",
        "ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress",
        "ec2:ModifySecurityGroupRules", "ec2:UpdateSecurityGroupRuleDescriptionsIngress", "ec2:UpdateSecurityGroupRuleDescriptionsEgress",
        "ec2:CreateRoute", "ec2:ReplaceRoute", "ec2:DeleteRoute", "ec2:DeleteRouteTable",
        "ec2:ModifySubnetAttribute", "ec2:ModifyVpcAttribute", "ec2:ModifyVpcEndpoint",
        "ec2:DeleteVpcEndpoints", "ec2:DeleteSubnet", "ec2:DeleteSecurityGroup", "ec2:DeleteVpc",
        "ec2:DeleteNatGateway", "ec2:ReleaseAddress",
      ]
      Resource  = local.ci_dev_network_arns
      Condition = local.ci_dev_resource_tag
    },
    {
      # The default security group is created by VPC before Terraform can tag it.
      Sid      = "AdoptDefaultSecurityGroup"
      Effect   = "Allow"
      Action   = "ec2:CreateTags"
      Resource = "${local.ci_dev_ec2}:security-group/*"
      Condition = {
        Null = { "aws:ResourceTag/Environment" = "true" }
        StringEquals = {
          "aws:RequestTag/Environment" = local.ci_apply_environment
          "aws:RequestTag/Name"        = "${local.ci_dev_prefix}-vpc-${var.common.region_code}-application-default-sg"
        }
      }
    },
    {
      Sid       = "ClearUntaggedDefaultGroupRules"
      Effect    = "Allow"
      Action    = ["ec2:RevokeSecurityGroupIngress", "ec2:RevokeSecurityGroupEgress"]
      Resource  = "${local.ci_dev_ec2}:security-group/*"
      Condition = { Null = { "aws:ResourceTag/Environment" = "true" } }
    },
    {
      Sid      = "UpdateDevEc2Tags"
      Effect   = "Allow"
      Action   = ["ec2:CreateTags", "ec2:DeleteTags"]
      Resource = concat(local.ci_dev_network_arns, [for resource_type in ["instance", "network-interface", "volume"] : "${local.ci_dev_ec2}:${resource_type}/*"])
      Condition = {
        StringEquals                   = { "aws:ResourceTag/Environment" = local.ci_apply_environment }
        StringEqualsIfExists           = { "aws:RequestTag/Environment" = local.ci_apply_environment }
        "ForAllValues:StringNotEquals" = { "aws:TagKeys" = ["Environment"] }
      }
    },
  ]

  ci_dev_compute_statements = [
    {
      Sid       = "LaunchTaggedInstances"
      Effect    = "Allow"
      Action    = "ec2:RunInstances"
      Resource  = ["${local.ci_dev_ec2}:instance/*", "${local.ci_dev_ec2}:volume/*"]
      Condition = local.ci_dev_request_tag
    },
    {
      Sid       = "LaunchIntoDevNetwork"
      Effect    = "Allow"
      Action    = "ec2:RunInstances"
      Resource  = ["${local.ci_dev_ec2}:subnet/*", "${local.ci_dev_ec2}:security-group/*"]
      Condition = local.ci_dev_resource_tag
    },
    {
      Sid      = "LaunchImageAndNetworkInterface"
      Effect   = "Allow"
      Action   = "ec2:RunInstances"
      Resource = ["${local.ci_arn_prefix}:ec2:${var.common.aws_region}::image/*", "${local.ci_dev_ec2}:network-interface/*"]
    },
    {
      Sid       = "ManageDevInstances"
      Effect    = "Allow"
      Action    = ["ec2:ModifyInstanceAttribute", "ec2:ModifyInstanceMetadataOptions", "ec2:StopInstances", "ec2:StartInstances", "ec2:TerminateInstances"]
      Resource  = "${local.ci_dev_ec2}:instance/*"
      Condition = local.ci_dev_resource_tag
    },
    {
      Sid       = "DescribeInstanceAttributes"
      Effect    = "Allow"
      Action    = ["ec2:DescribeInstanceAttribute", "ec2:DescribeVpcAttribute", "ec2:DescribeSecurityGroupRules", "ec2:DescribeTags"]
      Resource  = "*"
      Condition = local.ci_dev_region
    },
  ]
}
