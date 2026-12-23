resource "aws_ecr_repository" "this" {
  for_each = var.ecr.repository_names

  name                 = each.value
  image_tag_mutability = "IMMUTABLE"
  force_delete         = var.ecr.force_delete
  tags = merge(var.ecr.tags, {
    Name = try("${var.ecr.tags.Name}-${each.key}", each.value)
  })
}

resource "aws_iam_role_policy" "this" {
  for_each = var.ecr.role_access

  role = each.value.role_name
  name = each.value.policy_name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = concat(
          ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"],
          each.value.allow_push ? [
            "ecr:DescribeRepositories", "ecr:DescribeImages", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
            "ecr:CompleteLayerUpload", "ecr:PutImage"
          ] : []
        )
        Resource = [for repository in aws_ecr_repository.this : repository.arn]
      }
    ]
  })
}
