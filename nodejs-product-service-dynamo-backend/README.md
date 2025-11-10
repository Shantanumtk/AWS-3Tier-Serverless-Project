# Node.js Product Service – AWS Lambda + DynamoDB + Secrets Manager

This service is a **Node.js** product CRUD API running as a **containerized AWS Lambda** function.

* **Runtime**: Node.js 20 (Lambda container image)
* **Database**: Amazon DynamoDB (`ProductsTable`)
* **Config**: AWS Secrets Manager (table name)
* **Compute**: AWS Lambda (`nodejs-dynamo-lambda`)
* **Access**: API Gateway HTTP API (or Lambda Function URL)

---

## 1. Prerequisites

* AWS account with permissions for:

  * DynamoDB, Secrets Manager
  * ECR, Lambda, IAM
  * (Optionally) API Gateway
* AWS CLI v2 installed and configured (`aws configure`)
* Docker with `buildx` enabled
* Node.js 18+ locally (for building)

Environment assumptions (update if needed):

```bash
export AWS_REGION=us-west-2
export PRODUCTS_TABLE=ProductsTable
export PRODUCTS_SECRET_NAME=serverless-3tier/prod/product-service
export ECR_REPO=node-product-service
export LAMBDA_FUNCTION_NAME=nodejs-dynamo-lambda
export LAMBDA_ROLE_NAME=node-product-service-lambda-role
```

---

## 2. Project Structure

Create the project folder:

```bash
mkdir nodejs-product-service-dynamo-backend
cd nodejs-product-service-dynamo-backend
mkdir src
```

Structure:

```text
nodejs-product-service-dynamo-backend/
  src/
    handler.js
    dynamo.js
    validation.js
  package.json
  Dockerfile
  build_and_push_ecr.sh
```

---

## 3. package.json

Create `package.json`:

```json
{
  "name": "node-product-service-dynamodb",
  "version": "1.0.0",
  "description": "Product CRUD service on AWS Lambda using Node.js and DynamoDB",
  "main": "src/handler.js",
  "type": "module",
  "scripts": {
    "start": "node src/handler.js"
  },
  "dependencies": {
    "@aws-sdk/client-dynamodb": "^3.645.0",
    "@aws-sdk/lib-dynamodb": "^3.645.0",
    "@aws-sdk/client-secrets-manager": "^3.645.0"
  }
}
```

Install deps (optional for local dev):

```bash
npm install
```

---

## 4. Validation – `src/validation.js`

```js
// src/validation.js

export function validateProductPayload(body) {
  const errors = [];

  if (!body || typeof body !== "object") {
    errors.push("Payload must be a JSON object");
    return { valid: false, errors };
  }

  if (!body.name || typeof body.name !== "string") {
    errors.push("name is required and must be a string");
  }

  if (
    body.description !== undefined &&
    body.description !== null &&
    typeof body.description !== "string"
  ) {
    errors.push("description must be a string if provided");
  }

  if (body.price === undefined || typeof body.price !== "number") {
    errors.push("price is required and must be a number");
  } else if (body.price < 0) {
    errors.push("price must be >= 0");
  }

  return { valid: errors.length === 0, errors };
}
```

---

## 5. DynamoDB + Secrets – `src/dynamo.js`

This module:

* Reads `PRODUCTS_SECRET_NAME` env var
* Fetches secret from Secrets Manager
* Extracts `PRODUCTS_TABLE`
* Uses DynamoDBDocumentClient for CRUD

```js
// src/dynamo.js
import { DynamoDBClient } from "@aws-sdk/client-dynamodb";
import {
  DynamoDBDocumentClient,
  GetCommand,
  PutCommand,
  ScanCommand,
  UpdateCommand,
  DeleteCommand,
} from "@aws-sdk/lib-dynamodb";
import {
  SecretsManagerClient,
  GetSecretValueCommand,
} from "@aws-sdk/client-secrets-manager";

const REGION = process.env.AWS_REGION || "us-west-2";
const PRODUCTS_SECRET_NAME = process.env.PRODUCTS_SECRET_NAME;

const dynamoClient = new DynamoDBClient({ region: REGION });
const docClient = DynamoDBDocumentClient.from(dynamoClient);

const smClient = new SecretsManagerClient({ region: REGION });

let TABLE_NAME;

async function ensureConfig() {
  if (TABLE_NAME) return;

  if (!PRODUCTS_SECRET_NAME) {
    throw new Error("PRODUCTS_SECRET_NAME env var is not set");
  }

  const res = await smClient.send(
    new GetSecretValueCommand({
      SecretId: PRODUCTS_SECRET_NAME,
    })
  );

  const secretString = res.SecretString;
  if (!secretString) {
    throw new Error("Secret string is empty for " + PRODUCTS_SECRET_NAME);
  }

  const secret = JSON.parse(secretString);
  TABLE_NAME = secret.PRODUCTS_TABLE;

  if (!TABLE_NAME) {
    throw new Error("PRODUCTS_TABLE missing in product service secret");
  }
}

export async function createProduct(product) {
  await ensureConfig();

  const item = {
    productId: product.productId,
    name: product.name,
    description: product.description ?? null,
    price: product.price,
    createdAt: new Date().toISOString(),
    updatedAt: new Date().toISOString(),
  };

  await docClient.send(
    new PutCommand({
      TableName: TABLE_NAME,
      Item: item,
      ConditionExpression: "attribute_not_exists(productId)",
    })
  );

  return item;
}

export async function listProducts() {
  await ensureConfig();

  const result = await docClient.send(
    new ScanCommand({
      TableName: TABLE_NAME,
    })
  );
  return result.Items ?? [];
}

export async function getProduct(productId) {
  await ensureConfig();

  const result = await docClient.send(
    new GetCommand({
      TableName: TABLE_NAME,
      Key: { productId },
    })
  );
  return result.Item || null;
}

export async function updateProduct(productId, updates) {
  await ensureConfig();

  const now = new Date().toISOString();

  const result = await docClient.send(
    new UpdateCommand({
      TableName: TABLE_NAME,
      Key: { productId },
      UpdateExpression:
        "SET #name = :name, #desc = :description, #price = :price, updatedAt = :updatedAt",
      ExpressionAttributeNames: {
        "#name": "name",
        "#desc": "description",
        "#price": "price",
      },
      ExpressionAttributeValues: {
        ":name": updates.name,
        ":description": updates.description ?? null,
        ":price": updates.price,
        ":updatedAt": now,
      },
      ConditionExpression: "attribute_exists(productId)",
      ReturnValues: "ALL_NEW",
    })
  );

  return result.Attributes;
}

export async function deleteProduct(productId) {
  await ensureConfig();

  await docClient.send(
    new DeleteCommand({
      TableName: TABLE_NAME,
      Key: { productId },
      ConditionExpression: "attribute_exists(productId)",
    })
  );
}
```

---

## 6. Lambda Handler – `src/handler.js`

The handler expects **HTTP API v2 / API Gateway / Function URL** events.

```js
// src/handler.js
import crypto from "crypto";
import {
  createProduct,
  listProducts,
  getProduct,
  updateProduct,
  deleteProduct,
} from "./dynamo.js";
import { validateProductPayload } from "./validation.js";

function jsonResponse(statusCode, body) {
  return {
    statusCode,
    headers: {
      "Content-Type": "application/json",
    },
    body: JSON.stringify(body),
  };
}

export const handler = async (event) => {
  try {
    const method = event?.requestContext?.http?.method || "GET";
    const rawPath = event?.rawPath || "/";
    const path = rawPath.replace(/\/+$/, "") || "/";

    if (method === "GET" && path === "/health") {
      return jsonResponse(200, { status: "ok" });
    }

    if (path === "/products") {
      if (method === "GET") {
        const products = await listProducts();
        return jsonResponse(200, products);
      }

      if (method === "POST") {
        const body = event.body ? JSON.parse(event.body) : null;
        const { valid, errors } = validateProductPayload(body);
        if (!valid) {
          return jsonResponse(400, { errors });
        }

        const product = {
          productId: crypto.randomUUID(),
          name: body.name,
          description: body.description,
          price: body.price,
        };

        const created = await createProduct(product);
        return jsonResponse(201, created);
      }
    }

    const productIdMatch = path.match(/^\/products\/([^/]+)$/);
    if (productIdMatch) {
      const productId = decodeURIComponent(productIdMatch[1]);

      if (method === "GET") {
        const item = await getProduct(productId);
        if (!item) return jsonResponse(404, { detail: "Product not found" });
        return jsonResponse(200, item);
      }

      if (method === "PUT") {
        const body = event.body ? JSON.parse(event.body) : null;
        const { valid, errors } = validateProductPayload(body);
        if (!valid) {
          return jsonResponse(400, { errors });
        }

        try {
          const updated = await updateProduct(productId, body);
          return jsonResponse(200, updated);
        } catch (err) {
          if (err.name === "ConditionalCheckFailedException") {
            return jsonResponse(404, { detail: "Product not found" });
          }
          console.error("Update error", err);
          return jsonResponse(500, { detail: "Internal server error" });
        }
      }

      if (method === "DELETE") {
        try {
          await deleteProduct(productId);
          return jsonResponse(200, { deleted: true });
        } catch (err) {
          if (err.name === "ConditionalCheckFailedException") {
            return jsonResponse(404, { detail: "Product not found" });
          }
          console.error("Delete error", err);
          return jsonResponse(500, { detail: "Internal server error" });
        }
      }
    }

    return jsonResponse(404, { detail: "Not found" });
  } catch (err) {
    console.error("Unhandled error in handler", err);
    return jsonResponse(500, { detail: "Internal server error" });
  }
};
```

---

## 7. Dockerfile (Node 20 Lambda, amd64)

Create `Dockerfile`:

```dockerfile
FROM public.ecr.aws/lambda/nodejs:20

WORKDIR /var/task

COPY package.json .
RUN npm install --only=production

COPY src ./src

CMD ["src/handler.handler"]
```

---

## 8. DynamoDB Table

Create the `ProductsTable` DynamoDB table:

```bash
aws dynamodb create-table \
  --table-name ProductsTable \
  --attribute-definitions AttributeName=productId,AttributeType=S \
  --key-schema AttributeName=productId,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region us-west-2
```

Verify:

```bash
aws dynamodb describe-table \
  --table-name ProductsTable \
  --region us-west-2 \
  --query "Table.TableStatus" --output text
# Should be ACTIVE
```

---

## 9. Secrets Manager – Table Name Config

Create `product-secret.json`:

```bash
cat > product-secret.json <<EOF
{
  "PRODUCTS_TABLE": "ProductsTable"
}
EOF
```

Create the secret:

```bash
aws secretsmanager create-secret \
  --name serverless-3tier/prod/product-service \
  --description "Config for Node product service (DynamoDB table name)" \
  --secret-string file://product-secret.json \
  --region us-west-2
```

To update later:

```bash
aws secretsmanager update-secret \
  --secret-id serverless-3tier/prod/product-service \
  --secret-string file://product-secret.json \
  --region us-west-2
```

---

## 10. Build & Push Image to ECR (amd64)

Create `build_and_push_ecr.sh`:

```bash
cat > build_and_push_ecr.sh <<'EOS'
#!/usr/bin/env bash
set -euo pipefail

AWS_REGION="${AWS_REGION:-us-west-2}"
ECR_REPO="${ECR_REPO:-node-product-service}"
IMAGE_TAG="${IMAGE_TAG:-v1}"
DOCKER_CONTEXT="${DOCKER_CONTEXT:-.}"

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


```
