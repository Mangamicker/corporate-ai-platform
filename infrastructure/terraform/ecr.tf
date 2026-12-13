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

  # At most 10 images of about 51 MB stay under the 0.5 GB that ADR 0001 prices: rule 3 keeps 9, and rule 2 adds 1 only when PROD's image is older than those 9.
  # CI tags an image prod-<commit> once it passes in PROD. A rollback returns to the newest such image, and a lower-priority rule never expires an image that rule 2 matches.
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
        rulePriority = 2
        description  = "Keep the newest image that passed in PROD"
        selection = {
          tagStatus     = "tagged"
          tagPrefixList = ["prod-"]
          countType     = "imageCountMoreThan"
          countNumber   = 1
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 3
        description  = "Keep the 9 most recent images"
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
