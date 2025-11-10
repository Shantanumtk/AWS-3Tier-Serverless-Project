#!/usr/bin/env bash
set -euo pipefail

AWS_REGION="${AWS_REGION:-us-west-2}"
ECR_REPO="${ECR_REPO:-node-product-service}"
IMAGE_TAG="${IMAGE_TAG:-v1}"
DOCKER_CONTEXT="${DOCKER_CONTEXT:-.}"

LAMBDA_FUNCTION_NAME="${LAMBDA_FUNCTION_NAME:-nodejs-dynamo-lambda}"
PRODUCTS_SECRET_NAME="${PRODUCTS_SECRET_NAME:-serverless-3tier/prod/product-service}"
LAMBDA_ROLE_ARN="${LAMBDA_ROLE_ARN:-}"  # required only on first create

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)

aws ecr describe-repositories \
  --repository-names "$ECR_REPO" \
  --region "$AWS_REGION" >/dev/null 2>&1 || \
aws ecr create-repository \
  --repository-name "$ECR_REPO" \
  --image-scanning-configuration scanOnPush=true \
  --image-tag-mutability MUTABLE \
  --region "$AWS_REGION" >/dev/null

aws ecr get-login-password --region "$AWS_REGION" \
  | docker login --username AWS --password-stdin "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"

docker buildx build \
  --platform linux/amd64 \
  --no-cache \
  -t "$ECR_REPO:$IMAGE_TAG" \
  "$DOCKER_CONTEXT" \
  --load

IMAGE_URI="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPO:$IMAGE_TAG"
docker tag "$ECR_REPO:$IMAGE_TAG" "$IMAGE_URI"
docker push "$IMAGE_URI"

echo "IMAGE_URI=$IMAGE_URI"


if aws lambda get-function \
  --function-name "$LAMBDA_FUNCTION_NAME" \
  --region "$AWS_REGION" >/dev/null 2>&1; then

  echo "Lambda '$LAMBDA_FUNCTION_NAME' exists, updating code and environment..."
  aws lambda update-function-code \
    --function-name "$LAMBDA_FUNCTION_NAME" \
    --image-uri "$IMAGE_URI" \
    --region "$AWS_REGION"

  aws lambda update-function-configuration \
    --function-name "$LAMBDA_FUNCTION_NAME" \
    --environment "Variables={PRODUCTS_SECRET_NAME=$PRODUCTS_SECRET_NAME}" \
    --region "$AWS_REGION"

else
  if [ -z "$LAMBDA_ROLE_ARN" ]; then
    echo "LAMBDA_ROLE_ARN is not set and function '$LAMBDA_FUNCTION_NAME' does not exist."
    echo "Set LAMBDA_ROLE_ARN to your IAM role ARN and re-run."
    exit 1
  fi

  echo "Lambda '$LAMBDA_FUNCTION_NAME' does not exist, creating it..."
  aws lambda create-function \
    --function-name "$LAMBDA_FUNCTION_NAME" \
    --package-type Image \
    --code ImageUri="$IMAGE_URI" \
    --role "$LAMBDA_ROLE_ARN" \
    --timeout 30 \
    --memory-size 512 \
    --environment "Variables={PRODUCTS_SECRET_NAME=$PRODUCTS_SECRET_NAME}" \
    --architectures "x86_64" \
    --region "$AWS_REGION"
fi

echo "Done. Lambda function: $LAMBDA_FUNCTION_NAME"
echo "Using image: $IMAGE_URI"
