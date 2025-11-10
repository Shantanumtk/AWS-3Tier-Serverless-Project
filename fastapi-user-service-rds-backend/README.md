# FastAPI User Service – AWS Lambda + RDS + Secrets Manager (Serverless 2-Tier)

This project is a **FastAPI** user CRUD service running as a **containerized AWS Lambda** function.

* **API**: FastAPI + Mangum (ASGI → Lambda)
* **DB**: Amazon RDS (PostgreSQL)
* **Secrets**: AWS Secrets Manager (DB creds)
* **Compute**: AWS Lambda (container image, x86_64)
* **Networking**: Custom VPC with private subnets
* **Image Registry**: Amazon ECR
* **Access**: Lambda Function URL (can later be swapped for API Gateway)

---

## 1. Prerequisites

* AWS account with permissions to create:

  * VPC, subnets, security groups
  * RDS, Secrets Manager
  * ECR, Lambda, IAM roles and policies
* **AWS CLI v2** installed and configured (`aws configure`)
* **Docker** + **buildx** enabled (Docker Desktop on Mac is fine)
* Python 3.10+ locally (optional, for local testing)

Environment assumptions (change as you like):

```bash
AWS_REGION=us-west-2
ECR_REPO=fastapi-user-service
LAMBDA_FUNCTION_NAME=fastapi-user-service-lambda-function
SECRET_NAME=serverless-3tier/prod/rds-user-db
```

---

## 2. Project Structure

Minimal structure (Python code already present):

```text
fastapi-user-service-rds-backend/
  app/
    __init__.py
    main.py        # FastAPI app + Mangum handler
    models.py      # SQLAlchemy models
    schemas.py     # Pydantic schemas (uses EmailStr)
    database.py    # DB session + engine from Secrets Manager
    config.py      # get_database_url() (reads from Secrets Manager)
  requirements.txt
  Dockerfile
  setup_rds_secrets.sh
  build_and_push_ecr.sh
```

`requirements.txt` (final):

```text
fastapi
uvicorn
mangum
SQLAlchemy
psycopg2-binary
boto3
pydantic[email]
email-validator
```

`Dockerfile` (summary of what we’re using):

```dockerfile
FROM public.ecr.aws/lambda/python:3.11

WORKDIR /var/task

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app

CMD ["app.main.handler"]
```

---

## 3. Step 1 – Create VPC + RDS + Secrets Manager

We use a helper script to:

* Create a fresh VPC
* Create two **private subnets**
* Create a **DB subnet group**
* Create a **DB security group**
* Create a **Postgres RDS** instance
* Create a **Secrets Manager secret** with DB credentials

From inside the repo:

```bash
cd fastapi-user-service-rds-backend
chmod +x setup_rds_secrets.sh
```

Run:

```bash
AWS_REGION=us-west-2 \
DB_NAME=usersdb \
MASTER_USERNAME=dbuser \
MASTER_PASSWORD='SuperSecurePassword123!' \
SECRET_NAME=serverless-3tier/prod/rds-user-db \
./setup_rds_secrets.sh
```

At the end it prints something like:

```text
VPC ID             : vpc-0881b45d4a8667e68
Private Subnet 1 ID: subnet-0b8eb730e03900395
Private Subnet 2 ID: subnet-034086c44efc31d8c
DB Subnet Group    : users-db-subnet-group-1762733073
DB SG ID           : sg-0f1aaded3207258e0

RDS instance ID    : users-rds-instance
RDS endpoint       : users-rds-instance.cz646gs2gg9f.us-west-2.rds.amazonaws.com
DB name            : usersdb
Secret name        : serverless-3tier/prod/rds-user-db
```

Important outputs to keep:

* `VPC_ID`
* `PRIVATE_SUBNET_1`, `PRIVATE_SUBNET_2`
* `DB_SG_ID`
* `SECRET_NAME` (`serverless-3tier/prod/rds-user-db`)

---

## 4. Step 2 – Build & Push Docker Image to ECR (amd64)

Script: `build_and_push_ecr.sh` builds for **linux/amd64** and pushes to ECR.

Make executable:

```bash
chmod +x build_and_push_ecr.sh
```

Run:

```bash
AWS_REGION=us-west-2 \
ECR_REPO=fastapi-user-service \
IMAGE_TAG=v4 \
./build_and_push_ecr.sh
```

Output ends with:

```text
Image pushed to ECR:
  443071119316.dkr.ecr.us-west-2.amazonaws.com/fastapi-user-service:v4
```

Record:

```bash
IMAGE_URI=443071119316.dkr.ecr.us-west-2.amazonaws.com/fastapi-user-service:v4
```

---

## 5. Step 3 – Create IAM Role for Lambda

Create the role and attach permissions:

```bash
AWS_REGION=us-west-2
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
LAMBDA_ROLE_NAME=fastapi-user-service-lambda-role
SECRET_NAME=serverless-3tier/prod/rds-user-db
```

Trust policy:

```bash
cat > trust-policy.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": { "Service": "lambda.amazonaws.com" },
      "Action": "sts:AssumeRole"
    }
  ]
}
EOF

aws iam create-role \
  --role-name "$LAMBDA_ROLE_NAME" \
  --assume-role-policy-document file://trust-policy.json \
  --region "$AWS_REGION"
```

Attach managed policies:

```bash
aws iam attach-role-policy \
  --role-name "$LAMBDA_ROLE_NAME" \
  --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole \
  --region "$AWS_REGION"

aws iam attach-role-policy \
  --role-name "$LAMBDA_ROLE_NAME" \
  --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole \
  --region "$AWS_REGION"
```

Inline policy for Secrets Manager:

```bash
SECRET_ARN=$(aws secretsmanager describe-secret \
  --secret-id "$SECRET_NAME" \
  --region "$AWS_REGION" \
  --query ARN --output text)

cat > lambda-secrets-policy.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": [
        "secretsmanager:GetSecretValue",
        "secretsmanager:DescribeSecret"
      ],
      "Resource": "$SECRET_ARN*"
    }
  ]
}
EOF

aws iam put-role-policy \
  --role-name "$LAMBDA_ROLE_NAME" \
  --policy-name lambda-read-rds-secret \
  --policy-document file://lambda-secrets-policy.json \
  --region "$AWS_REGION"
```

---

## 6. Step 4 – Create Lambda Function from Container Image

Use the VPC + subnets + SG from the RDS script:

```bash
VPC_ID=vpc-0881b45d4a8667e68
SUBNET_IDS="subnet-0b8eb730e03900395,subnet-034086c44efc31d8c"
DB_SG_ID=sg-0f1aaded3207258e0
IMAGE_URI=443071119316.dkr.ecr.us-west-2.amazonaws.com/fastapi-user-service:v4
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
LAMBDA_ROLE_ARN="arn:aws:iam::$ACCOUNT_ID:role/$LAMBDA_ROLE_NAME"
LAMBDA_FUNCTION_NAME=fastapi-user-service-lambda-function
AWS_REGION=us-west-2
```

Create the function:

```bash
aws lambda create-function \
  --function-name "$LAMBDA_FUNCTION_NAME" \
  --package-type Image \
  --code ImageUri="$IMAGE_URI" \
  --role "$LAMBDA_ROLE_ARN" \
  --timeout 30 \
  --memory-size 512 \
  --vpc-config "SubnetIds=$SUBNET_IDS,SecurityGroupIds=$DB_SG_ID" \
  --environment "Variables={DB_SECRET_NAME=$SECRET_NAME}" \
  --region "$AWS_REGION"
```

Later, to deploy a new image version:

```bash
aws lambda update-function-code \
  --function-name "$LAMBDA_FUNCTION_NAME" \
  --image-uri "$IMAGE_URI" \
  --region "$AWS_REGION"
```

---

## 7. Step 5 – Create VPC Endpoint for Secrets Manager (optional but recommended)

From inside the same region/VPC:

```bash
VPC_ID=vpc-0881b45d4a8667e68
AWS_REGION=us-west-2
DB_SG_ID=sg-0f1aaded3207258e0

aws ec2 create-vpc-endpoint \
  --vpc-id "$VPC_ID" \
  --vpc-endpoint-type Interface \
  --service-name "com.amazonaws.$AWS_REGION.secretsmanager" \
  --subnet-ids subnet-0b8eb730e03900395 subnet-034086c44efc31d8c \
  --security-group-ids "$DB_SG_ID" \
  --region "$AWS_REGION"
```

This allows Lambda in private subnets to reach Secrets Manager without a NAT Gateway.

---

## 8. Step 6 – Create Lambda Function URL

Enable a public Function URL for quick testing:

```bash
AWS_REGION=us-west-2
LAMBDA_FUNCTION_NAME=fastapi-user-service-lambda-function

aws lambda create-function-url-config \
  --function-name "$LAMBDA_FUNCTION_NAME" \
  --auth-type NONE \
  --region "$AWS_REGION"
```

Get the URL:

```bash
FUNCTION_URL=$(aws lambda get-function-url-config \
  --function-name "$LAMBDA_FUNCTION_NAME" \
  --region "$AWS_REGION" \
  --query FunctionUrl --output text)

echo "$FUNCTION_URL"
```

Example:

```text
https://lqbwvsunw4mazxyrysgn4l7p4a0gbuaw.lambda-url.us-west-2.on.aws/
```

---

## 9. Step 7 – Test Endpoints

Set the URL once:

```bash
FUNCTION_URL="https://lqbwvsunw4mazxyrysgn4l7p4a0gbuaw.lambda-url.us-west-2.on.aws"
```

Health:

```bash
curl "$FUNCTION_URL/health"
```

Create user:

```bash
curl -X POST "$FUNCTION_URL/users" \
  -H "Content-Type: application/json" \
  -d '{"name":"Shantanu","email":"shantanu@example.com"}'
```

List users:

```bash
curl "$FUNCTION_URL/users"
```

Get user by id:

```bash
curl "$FUNCTION_URL/users/1"
```

Update user:

```bash
curl -X PUT "$FUNCTION_URL/users/1" \
  -H "Content-Type: application/json" \
  -d '{"name":"Shantanu Updated","email":"shantanu.updated@example.com"}'
```

Delete user:

```bash
curl -X DELETE "$FUNCTION_URL/users/1"
```

Check current list:

```bash
curl "$FUNCTION_URL/users"
```

Open interactive Swagger UI:

```bash
open "$FUNCTION_URL/docs"
```

---

## 10. Operational Notes

* To change Python code:

  1. Edit files in `app/`
  2. Rebuild/push image with new tag via `build_and_push_ecr.sh`
  3. Run `aws lambda update-function-code` with the new `IMAGE_URI`
* To rotate DB credentials:

  * Update the RDS user password
  * Update the secret `serverless-3tier/prod/rds-user-db` in Secrets Manager
  * No code or Lambda changes needed
* To tighten security:

  * Restrict the DB SG to only allow ingress from a dedicated **Lambda SG**
  * Enable auth on Function URL or switch to API Gateway with IAM/JWT auth

