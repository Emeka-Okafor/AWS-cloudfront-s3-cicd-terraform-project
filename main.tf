terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

resource "aws_s3_bucket" "industrial_sample" {
  bucket = "industry-test-${data.aws_caller_identity.current.account_id}"

  tags = {
    Name        = "Industry-sample"
    Environment = "Prod"
  }
}

resource "aws_s3_bucket_public_access_block" "public" {
  bucket = aws_s3_bucket.industrial_sample.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}


resource "aws_s3_bucket_versioning" "versioning_example" {
  bucket = aws_s3_bucket.industrial_sample.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_ownership_controls" "example" {
  bucket = aws_s3_bucket.industrial_sample.id
  rule {
    object_ownership = "BucketOwnerPreferred"
   }
 }

data "aws_caller_identity" "current" {}

 
resource "aws_kms_key" "s3_key" {
  description             = "This key is used to encrypt s3 and codepipeline bucket objects"
  deletion_window_in_days = 10

  policy = jsonencode({
    Version = "2012-10-17"
  
      Statement = [
      
       { 
        Sid    = "EnableRootPermissions"
        Effect = "Allow"
        
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        } 
       
        Action   = "kms:*"
        Resource = "*"
     
      },

      {
        Sid =  "AllowS3ToUseKey"
        Effect = "Allow"
        
        Principal = {
          Service = "s3.amazonaws.com"
        }
         
         Action = [
          
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:ReEncrypt*",
          "kms:GenerateDataKey*",
          "kms:DescribeKey"
        
        ]
        
        Resource = "*"
         
        Condition = { 
          StringEquals = {
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
            "kms:ViaService"    = "s3.us-east-1.amazonaws.com"
         }
         
         ArnLike = {
           "aws:SourceArn" = "arn:aws:s3:::${aws_s3_bucket.industrial_sample.bucket}"
          }
         }
        }
       ]
     })
    }    
  


resource "aws_s3_bucket_server_side_encryption_configuration" "example" {
  bucket = aws_s3_bucket.industrial_sample.id

  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.s3_key.arn
      sse_algorithm     =  "AES256"
    }
  }
}

data "aws_iam_policy_document" "origin_bucket_policy" {
  statement {
    sid    = "AllowCloudFrontAcess"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    actions = ["s3:GetObject"]

    resources = [
      "${aws_s3_bucket.industrial_sample.arn}/*",
    ]

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.s3_distribution.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "s3_cloudfront_allow" {
  bucket = aws_s3_bucket.industrial_sample.id
  policy = data.aws_iam_policy_document.origin_bucket_policy.json
}

locals {
  s3_origin_id = "myS3Origin"
  my_domain    = "mydomain.com"
}

data "aws_acm_certificate" "my_domain" {
  region   = "us-east-1"
  domain   = "*.${local.my_domain}"
  statuses = ["ISSUED"]
}

resource "aws_cloudfront_origin_access_control" "default" {
  name                              = "default-oac"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "s3_distribution" {
  origin {
    domain_name              = aws_s3_bucket.industrial_sample.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.default.id
    origin_id                = local.s3_origin_id
  }

  enabled             = true
  default_root_object = "index.html"

 default_cache_behavior {
    allowed_methods  = ["GET", "HEAD"]
    cached_methods   = ["GET", "HEAD"]
    target_origin_id = local.s3_origin_id

    forwarded_values {
      query_string = false

      cookies {
        forward = "none"
      }
    }

    viewer_protocol_policy =  "redirect-to-https"
    min_ttl                = 0
    default_ttl            = 3600
    max_ttl                = 86400
  }


 ordered_cache_behavior {
    path_pattern     = "/content/immutable/*"
    allowed_methods  = ["GET", "HEAD"]
    cached_methods   = ["GET", "HEAD"]
    target_origin_id = local.s3_origin_id

    forwarded_values {
      query_string = false
      headers      = ["Origin"]

      cookies {
        forward = "none"
      }
    }

    min_ttl                = 0
    default_ttl            = 86400
    max_ttl                = 31536000
    compress               = true
    viewer_protocol_policy = "redirect-to-https"
  }

ordered_cache_behavior {
    path_pattern     = "/content/*"
    allowed_methods  = ["GET", "HEAD"]
    cached_methods   = ["GET", "HEAD"]
    target_origin_id = local.s3_origin_id

    forwarded_values {
      query_string = false

      cookies {
        forward = "none"
      }
    }

    min_ttl                = 0
    default_ttl            = 3600
    max_ttl                = 86400
    compress               = true
    viewer_protocol_policy = "redirect-to-https"
  }
 price_class = "PriceClass_200"

  restrictions {
    geo_restriction {
      restriction_type = "none"
      locations        = []
    }
  }

   tags = {
    Environment = "production"
  }

  viewer_certificate {
  acm_certificate_arn      = data.aws_acm_certificate.my_domain.arn
  ssl_support_method       = "sni-only"
  minimum_protocol_version = "TLSv1.2_2021"
 }
}



resource "aws_kms_key" "codepipeline_key" {
  description             = "KMS key for CodePipeline artifacts"
  deletion_window_in_days = 10
  enable_key_rotation     = true

  policy = jsonencode({
    Version = "2012-10-17"
    
    Statement = [
      # Root account admin access
      {
        Sid    = "EnableRootPermissions"
        Effect = "Allow"
        
        Principal = {
          AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"
        }
        
        Action   = "kms:*"
        Resource = "*"
      
      },

       # CodeBuild role usage  
      {
        Sid    = "AllowCodeBuildRole"
        Effect = "Allow"

        Principal = {
          AWS = aws_iam_role.codebuild_role.arn
        }

        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:GenerateDataKey*",
          "kms:DescribeKey"
        ]

        Resource = "*"
      },

      # CodePipeline role usage
      {
        Sid    = "AllowCodePipelineRole"
        Effect = "Allow"
        
        Principal = {
          AWS = aws_iam_role.codepipeline_role.arn
        }
        
        Action = [
          "kms:Encrypt",
          "kms:Decrypt",
          "kms:GenerateDataKey",
          "kms:DescribeKey"
        ]
       
       Resource = "*"
      }
     ]
    })
   }

   

resource "aws_kms_alias" "s3kmskey" {
  name          = "alias/codepipeline-artifacts"
  target_key_id = aws_kms_key.codepipeline_key.key_id
}

data "aws_iam_policy_document" "codepipeline_assume_role" {
  statement {
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["codepipeline.amazonaws.com"]
    }

    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role" "codepipeline_role" {
  name               = "codepipeline-role"
  assume_role_policy = data.aws_iam_policy_document.codepipeline_assume_role.json
}




resource "aws_codepipeline" "codepipeline" {
  name = "test-codepipeline"

  role_arn = aws_iam_role.codepipeline_role.arn

  artifact_store {
    location = aws_s3_bucket.codepipeline_bucket.bucket
    type     = "S3"

    encryption_key {
      id   = aws_kms_key.codepipeline_key.id
      type = "KMS"
     }
    }

  stage {
    name = "Source"

    action {
      name             = "Source"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      output_artifacts = ["source_output"]

      configuration = {
        ConnectionArn    = aws_codestarconnections_connection.example.arn
        FullRepositoryId ="Emeka-Okafor/Meka-terraform-static-web-hosting"
        BranchName       = "main"
      }
    }
  }

  stage {
    name = "Build"

    action {
      name             = "Build"
      category         = "Build"
      owner            = "AWS"
      provider         = "CodeBuild"
      input_artifacts  = ["source_output"]
      output_artifacts = ["build_output"]
      version          = "1"

      configuration = {
        ProjectName = aws_codebuild_project.example.name

      }
    }
  }

  stage {
   name = "Deploy"

   action {
     name            = "DeployToS3"
     category        = "Deploy"
     owner           = "AWS"
     provider        = "S3"
     version         = "1"
     input_artifacts = ["build_output"]

     configuration = {
       BucketName = aws_s3_bucket.industrial_sample.bucket
       Extract    = "true"
     }
   }
 }
}

  

resource "aws_codestarconnections_connection" "example" {
  name          = "example-connection"
  provider_type = "GitHub"
}

resource "aws_s3_bucket" "codepipeline_bucket" {
  bucket = "test-bucket-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket_public_access_block" "codepipeline_bucket_pab" {
  bucket = aws_s3_bucket.codepipeline_bucket.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "codepipeline_bucket" {
  bucket = aws_s3_bucket.codepipeline_bucket.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     =  "AES256"
    }
  }
}

data "aws_iam_policy_document" "codepipeline_policy" {

statement {
    effect = "Allow"

    actions = ["s3:GetBucketVersioning"]

    resources = [aws_s3_bucket.codepipeline_bucket.arn]
    
  }  

statement {
    effect = "Allow"

    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
      "s3:PutObjectAcl",
      "s3:PutObject",
    ]

    resources = [
      "${aws_s3_bucket.codepipeline_bucket.arn}/*"
  ]
}

  statement {
    effect    = "Allow"
    actions   = ["codestar-connections:UseConnection"]
    resources = [aws_codestarconnections_connection.example.arn]
  }

  statement {
    effect = "Allow"

    actions = [
      "codebuild:BatchGetBuilds",
      "codebuild:StartBuild",
    ]

    resources = ["*"]
  }

 statement {
  effect = "Allow"

  actions = [
    "kms:Encrypt",
    "kms:Decrypt",
    "kms:GenerateDataKey",
    "kms:DescribeKey"
  ]

  resources = [
    aws_kms_key.codepipeline_key.arn
  ]
}

statement {
  effect = "Allow"

  actions = [
    "cloudformation:CreateStack",
    "cloudformation:UpdateStack",
    "cloudformation:DeleteStack",
    "cloudformation:DescribeStacks",
    "cloudformation:DescribeStackEvents",
    "cloudformation:GetTemplate"
  ]

  resources = ["*"]
 }

statement {
  effect = "Allow"

  actions = [
    "iam:PassRole"
  ]

  resources = [
    aws_iam_role.codebuild_role.arn
  ]
 }
}



resource "aws_iam_role_policy" "codepipeline_policy" {
  name   = "codepipeline_policy"
  role   = aws_iam_role.codepipeline_role.id
  policy = data.aws_iam_policy_document.codepipeline_policy.json
}


data "aws_iam_policy_document" "assume_role" {
  statement {
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }

    actions = ["sts:AssumeRole"]
  }
}

resource "aws_iam_role" "codebuild_role" {
  name               = "codebuildRole"
  assume_role_policy = data.aws_iam_policy_document.assume_role.json
}

data "aws_iam_policy_document" "example" {
  statement {
    effect = "Allow"

    actions = [
      "logs:CreateLogGroup",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]

    resources = ["*"]
  }

statement {
  effect = "Allow"

  actions = [
    "codepipeline:PutJobSuccessResult",
    "codepipeline:PutJobFailureResult"
  ]

  resources = ["*"]
}

statement {
  effect = "Allow"

  actions = [
    "s3:GetObject",
    "s3:PutObject",
    "s3:GetBucketLocation"
  ]

  resources = [
    aws_s3_bucket.codepipeline_bucket.arn,
    "${aws_s3_bucket.codepipeline_bucket.arn}/*"
  ]
}
}



resource "aws_iam_role_policy" "example" {
  role   = aws_iam_role.codebuild_role.name
  policy = data.aws_iam_policy_document.example.json     
}

resource "aws_codebuild_project" "example" {
  name          = "test-project"
  build_timeout = 30
  
  service_role  = aws_iam_role.codebuild_role.arn

  artifacts {
  type = "CODEPIPELINE"
}

  environment {
    compute_type                = "BUILD_GENERAL1_SMALL"
    image                       = "aws/codebuild/standard:7.0"
    type                        = "LINUX_CONTAINER"
    image_pull_credentials_type = "CODEBUILD"

   }
 
  source {
    type = "CODEPIPELINE"
  }

  logs_config {
    cloudwatch_logs {
     group_name  = "/aws/codebuild/test-project"
     stream_name = "build-log"
   }
  }
}






