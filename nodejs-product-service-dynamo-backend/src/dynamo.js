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

/**
 * Lazy-load config from Secrets Manager and cache TABLE_NAME
 */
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
