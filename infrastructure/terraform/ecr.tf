resource "aws_ecr_repository" "platform" {
  name                 = "corporate-ai-platform"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false

  encryption_configuration {
    encryption_type = "AES256"
  }

  image_scanning_configuration {
    scan_on_push = false
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_ecr_lifecycle_policy" "platform" {
  repository = aws_ecr_repository.platform.name

  # The deployed image plus 9 others, about 51 MB each, stay under the 0.5 GB that ADR 0001 prices.
  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images one day after push"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 1
        }
        action = { type = "expire" }
      },
      {
        # Lambda fails the function if its image disappears. Only one image has this tag, so it never expires.
        rulePriority = 2
        description  = "Keep the image the Lambda function runs"
        selection = {
          tagStatus      = "tagged"
          tagPatternList = [local.platform_image_commit]
          countType      = "imageCountMoreThan"
          countNumber    = 1
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 3
        description  = "Keep the 9 most recent other images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 9
        }
        action = { type = "expire" }
      },
    ]
  })
}
