#!/usr/bin/env bash
set -euo pipefail

########################################
# CONFIG – tweak as needed
########################################

# Region
AWS_REGION="${AWS_REGION:-us-west-2}"

# Random suffix so we don't clash with old resources
SUFFIX="${SUFFIX:-$(date +%s)}"

# Core DB settings
DB_NAME="${DB_NAME:-usersdb}"
MASTER_USERNAME="${MASTER_USERNAME:-dbuser}"
MASTER_PASSWORD="${MASTER_PASSWORD:-ChangeMe123!}"   # <<< CHANGE THIS
DB_INSTANCE_CLASS="${DB_INSTANCE_CLASS:-db.t3.micro}"
DB_STORAGE_GB="${DB_STORAGE_GB:-20}"

# Resource names (auto-suffixed to avoid collisions)
VPC_NAME="${VPC_NAME:-serverless-rds-vpc-$SUFFIX}"
VPC_CIDR="${VPC_CIDR:-10.0.0.0/16}"

PRIVATE_SUBNET1_CIDR="${PRIVATE_SUBNET1_CIDR:-10.0.11.0/24}"
PRIVATE_SUBNET2_CIDR="${PRIVATE_SUBNET2_CIDR:-10.0.12.0/24}"

DB_INSTANCE_ID="${DB_INSTANCE_ID:-users-rds-instance-$SUFFIX}"
DB_SUBNET_GROUP_NAME="${DB_SUBNET_GROUP_NAME:-users-db-subnet-group-$SUFFIX}"
DB_SG_NAME="${DB_SG_NAME:-users-rds-sg-$SUFFIX}"

# Who can reach RDS? (for now: open on 5432; lock this down later!)
RDS_ALLOWED_CIDR="${RDS_ALLOWED_CIDR:-0.0.0.0/0}"

# Secrets Manager – this is the ONLY stable identifier you really care about
SECRET_NAME="${SECRET_NAME:-serverless-3tier/prod/rds-user-db}"

########################################
# SUMMARY
########################################

echo "=== Clean VPC + RDS + Secrets setup ==="
echo "Region              : $AWS_REGION"
echo "Suffix              : $SUFFIX"
echo
echo "VPC Name            : $VPC_NAME"
echo "VPC CIDR            : $VPC_CIDR"
echo "Private Subnet1 CIDR: $PRIVATE_SUBNET1_CIDR"
echo "Private Subnet2 CIDR: $PRIVATE_SUBNET2_CIDR"
echo
echo "DB Instance ID      : $DB_INSTANCE_ID"
echo "DB Name             : $DB_NAME"
echo "Master Username     : $MASTER_USERNAME"
echo "Instance Class      : $DB_INSTANCE_CLASS"
echo "Storage (GB)        : $DB_STORAGE_GB"
echo "DB Subnet Group     : $DB_SUBNET_GROUP_NAME"
echo "DB SG Name          : $DB_SG_NAME"
echo "RDS Allowed CIDR    : $RDS_ALLOWED_CIDR"
echo
echo "Secret Name         : $SECRET_NAME"
echo

########################################
# 0) Get two AZs
########################################

echo ">>> Fetching availability zones..."
AZS=($(aws ec2 describe-availability-zones \
  --region "$AWS_REGION" \
  --query 'AvailabilityZones[?State==`available`].ZoneName' \
  --output text))

if [ "${#AZS[@]}" -lt 2 ]; then
  echo "ERROR: Less than 2 available AZs found in region $AWS_REGION"
  exit 1
fi

AZ1="${AZS[0]}"
AZ2="${AZS[1]}"

echo "Using AZs: $AZ1, $AZ2"
echo

########################################
# 1) Create fresh VPC
########################################

echo ">>> Creating new VPC '$VPC_NAME'..."

VPC_ID=$(aws ec2 create-vpc \
  --region "$AWS_REGION" \
  --cidr-block "$VPC_CIDR" \
  --query 'Vpc.VpcId' \
  --output text)

aws ec2 create-tags \
  --region "$AWS_REGION" \
  --resources "$VPC_ID" \
  --tags "Key=Name,Value=$VPC_NAME"

aws ec2 modify-vpc-attribute \
  --region "$AWS_REGION" \
  --vpc-id "$VPC_ID" \
  --enable-dns-support "{\"Value\":true}"

aws ec2 modify-vpc-attribute \
  --region "$AWS_REGION" \
  --vpc-id "$VPC_ID" \
  --enable-dns-hostnames "{\"Value\":true}"

echo "Created VPC: $VPC_ID"
echo

########################################
# 2) Private subnets (for RDS & later Lambda)
########################################

echo ">>> Creating private subnets..."

PRIVATE_SUBNET1_ID=$(aws ec2 create-subnet \
  --region "$AWS_REGION" \
  --vpc-id "$VPC_ID" \
  --cidr-block "$PRIVATE_SUBNET1_CIDR" \
  --availability-zone "$AZ1" \
  --query 'Subnet.SubnetId' \
  --output text)

aws ec2 create-tags \
  --region "$AWS_REGION" \
  --resources "$PRIVATE_SUBNET1_ID" \
  --tags "Key=Name,Value=${VPC_NAME}-private-a"

echo "Created private subnet 1: $PRIVATE_SUBNET1_ID ($AZ1)"

PRIVATE_SUBNET2_ID=$(aws ec2 create-subnet \
  --region "$AWS_REGION" \
  --vpc-id "$VPC_ID" \
  --cidr-block "$PRIVATE_SUBNET2_CIDR" \
  --availability-zone "$AZ2" \
  --query 'Subnet.SubnetId' \
  --output text)

aws ec2 create-tags \
  --region "$AWS_REGION" \
  --resources "$PRIVATE_SUBNET2_ID" \
  --tags "Key=Name,Value=${VPC_NAME}-private-b"

echo "Created private subnet 2: $PRIVATE_SUBNET2_ID ($AZ2)"
echo

########################################
# 3) DB Subnet Group for RDS (always new)
########################################

echo ">>> Creating DB Subnet Group '$DB_SUBNET_GROUP_NAME'..."

aws rds create-db-subnet-group \
  --region "$AWS_REGION" \
  --db-subnet-group-name "$DB_SUBNET_GROUP_NAME" \
  --db-subnet-group-description "Subnet group for users RDS ($SUFFIX)" \
  --subnet-ids "$PRIVATE_SUBNET1_ID" "$PRIVATE_SUBNET2_ID"

echo "Created DB Subnet Group: $DB_SUBNET_GROUP_NAME"
echo

########################################
# 4) Security Group for RDS (in this VPC)
########################################

echo ">>> Creating Security Group '$DB_SG_NAME'..."

DB_SG_ID=$(aws ec2 create-security-group \
  --region "$AWS_REGION" \
  --group-name "$DB_SG_NAME" \
  --description "Security group for users RDS ($SUFFIX)" \
  --vpc-id "$VPC_ID" \
  --query 'GroupId' \
  --output text)

echo "Created DB Security Group: $DB_SG_ID"

aws ec2 authorize-security-group-ingress \
  --region "$AWS_REGION" \
  --group-id "$DB_SG_ID" \
  --ip-permissions "IpProtocol=tcp,FromPort=5432,ToPort=5432,IpRanges=[{CidrIp=$RDS_ALLOWED_CIDR,Description=\"Postgres access\"}]"

echo

########################################
# 5) Create RDS instance
########################################

echo ">>> Creating RDS instance '$DB_INSTANCE_ID' in custom VPC..."

aws rds create-db-instance \
  --db-instance-identifier "$DB_INSTANCE_ID" \
  --db-instance-class "$DB_INSTANCE_CLASS" \
  --engine postgres \
  --master-username "$MASTER_USERNAME" \
  --master-user-password "$MASTER_PASSWORD" \
  --allocated-storage "$DB_STORAGE_GB" \
  --db-name "$DB_NAME" \
  --backup-retention-period 0 \
  --no-publicly-accessible \
  --db-subnet-group-name "$DB_SUBNET_GROUP_NAME" \
  --vpc-security-group-ids "$DB_SG_ID" \
  --region "$AWS_REGION"

echo "Waiting for RDS instance to become available (this can take a few minutes)..."

aws rds wait db-instance-available \
  --db-instance-identifier "$DB_INSTANCE_ID" \
  --region "$AWS_REGION"

echo "RDS instance is available."
echo

########################################
# 6) Get RDS endpoint (host)
########################################

RDS_ENDPOINT="$(
  aws rds describe-db-instances \
    --db-instance-identifier "$DB_INSTANCE_ID" \
    --region "$AWS_REGION" \
    --query 'DBInstances[0].Endpoint.Address' \
    --output text
)"

echo "RDS endpoint (host): $RDS_ENDPOINT"
echo

########################################
# 7) Build secret JSON payload
########################################

cat > db-secret.json <<EOF
{
  "host": "$RDS_ENDPOINT",
  "port": 5432,
  "username": "$MASTER_USERNAME",
  "password": "$MASTER_PASSWORD",
  "dbname": "$DB_NAME"
}
EOF

echo "Generated db-secret.json:"
cat db-secret.json
echo

########################################
# 8) Create or update Secrets Manager secret
########################################

echo ">>> Creating/updating secret '$SECRET_NAME' in Secrets Manager..."

if aws secretsmanager describe-secret \
  --secret-id "$SECRET_NAME" \
  --region "$AWS_REGION" >/dev/null 2>&1; then
  echo "Secret exists. Updating secret value..."
  aws secretsmanager update-secret \
    --secret-id "$SECRET_NAME" \
    --secret-string file://db-secret.json \
    --region "$AWS_REGION"
else
  echo "Secret does not exist. Creating new secret..."
  aws secretsmanager create-secret \
    --name "$SECRET_NAME" \
    --description "RDS credentials for user service" \
    --secret-string file://db-secret.json \
    --region "$AWS_REGION"
fi

echo
echo "=== DONE ==="
echo "VPC ID             : $VPC_ID"
echo "Private Subnet 1 ID: $PRIVATE_SUBNET1_ID"
echo "Private Subnet 2 ID: $PRIVATE_SUBNET2_ID"
echo "DB Subnet Group    : $DB_SUBNET_GROUP_NAME"
echo "DB SG ID           : $DB_SG_ID"
echo
echo "RDS instance ID    : $DB_INSTANCE_ID"
echo "RDS endpoint       : $RDS_ENDPOINT"
echo "DB name            : $DB_NAME"
echo "Secret name        : $SECRET_NAME"
echo
echo "Use later for Lambda:"
echo "  SubnetIds=$PRIVATE_SUBNET1_ID,$PRIVATE_SUBNET2_ID"
echo "  SecurityGroupIds=<lambda-sg-in-$VPC_ID>"
echo "  DB_SECRET_NAME=$SECRET_NAME"
echo
