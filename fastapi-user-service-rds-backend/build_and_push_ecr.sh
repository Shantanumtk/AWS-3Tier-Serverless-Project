#!/usr/bin/env bash
set -euo pipefail

########################################
# CONFIG – tweak via env vars if needed
########################################

# AWS region
AWS_REGION="${AWS_REGION:-us-west-2}"

# ECR repo name (change if you want)
ECR_REPO="${ECR_REPO:-fastapi-user-service}"

# Image tag (e.g. v1, latest, etc.)
IMAGE_TAG="${IMAGE_TAG:-v4}"

# Docker build context (where Dockerfile lives)
DOCKER_CONTEXT="${DOCKER_CONTEXT:-.}"

########################################
# INFO
########################################

echo "=== Build & Push Lambda Image to ECR (amd64) ==="
echo "Region      : $AWS_REGION"
echo "ECR Repo    : $ECR_REPO"
echo "Image Tag   : $IMAGE_TAG"
echo "Context     : $DOCKER_CONTEXT"
echo

########################################
# 1) Get AWS account ID
########################################

echo ">>> Getting AWS account ID..."
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "Account ID  : $ACCOUNT_ID"
echo

########################################
# 2) Create ECR repo if not exists
########################################

echo ">>> Ensuring ECR repository '$ECR_REPO' exists..."

aws ecr describe-repositories \
  --repository-names "$ECR_REPO" \
  --region "$AWS_REGION" >/dev/null 2>&1 || \
aws ecr create-repository \
  --repository-name "$ECR_REPO" \
  --image-scanning-configuration scanOnPush=true \
  --image-tag-mutability MUTABLE \
  --region "$AWS_REGION" >/dev/null

echo "ECR repository ready."
echo

########################################
# 3) Login Docker to ECR
########################################

echo ">>> Logging Docker into ECR..."
aws ecr get-login-password --region "$AWS_REGION" \
  | docker login --username AWS --password-stdin "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
echo "Docker login successful."
echo

########################################
# 4) Build Docker image for linux/amd64
########################################

echo ">>> Building Docker image (platform=linux/amd64)..."

docker buildx build \
  --platform linux/amd64 \
  --no-cache \
  -t "$ECR_REPO:$IMAGE_TAG" \
  "$DOCKER_CONTEXT" \
  --load

echo "Image built locally as $ECR_REPO:$IMAGE_TAG"
echo

########################################
# 5) Tag and push to ECR
########################################

IMAGE_URI="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPO:$IMAGE_TAG"

echo ">>> Tagging image as: $IMAGE_URI"
docker tag "$ECR_REPO:$IMAGE_TAG" "$IMAGE_URI"

echo ">>> Pushing image to ECR..."
docker push "$IMAGE_URI"

echo
echo "=== DONE ==="
echo "Image pushed to ECR:"
echo "  $IMAGE_URI"
echo
echo "Use this for Lambda:"
echo "  IMAGE_URI=$IMAGE_URI"
echo

docker run --rm -it \
  --platform linux/amd64 \
  --entrypoint python \
  "$ECR_REPO:$IMAGE_TAG" \
  -c "import email_validator; print('email_validator OK')"
