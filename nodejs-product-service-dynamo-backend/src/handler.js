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
      "Access-Control-Allow-Origin": "*",
      "Access-Control-Allow-Headers": "Content-Type,Authorization",
      "Access-Control-Allow-Methods": "GET,POST,PUT,DELETE,OPTIONS",
    },
    body: JSON.stringify(body),
  };
}

export const handler = async (event) => {
  try {
    const method = event?.requestContext?.http?.method || "GET";
    const rawPath = event?.rawPath || "/";
    const path = rawPath.replace(/\/+$/, "") || "/";

    // CORS preflight
    if (method === "OPTIONS") {
      return {
        statusCode: 204,
        headers: {
          "Access-Control-Allow-Origin": "*",
          "Access-Control-Allow-Headers": "Content-Type,Authorization",
          "Access-Control-Allow-Methods": "GET,POST,PUT,DELETE,OPTIONS",
        },
        body: "",
      };
    }

    // Health check
    if (method === "GET" && path === "/health") {
      return jsonResponse(200, { status: "ok" });
    }

    // /products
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
          createdAt: new Date().toISOString(),
          updatedAt: new Date().toISOString(),
        };

        await createProduct(product);
        return jsonResponse(201, product);
      }
    }

    // /products/{id}
    if (path.startsWith("/products/")) {
      const productId = path.split("/")[2];

      if (method === "GET") {
        const product = await getProduct(productId);
        if (!product) {
          return jsonResponse(404, { detail: "Product not found" });
        }
        return jsonResponse(200, product);
      }

      if (method === "PUT") {
        const body = event.body ? JSON.parse(event.body) : null;
        const { valid, errors } = validateProductPayload(body);
        if (!valid) {
          return jsonResponse(400, { errors });
        }

        const updated = await updateProduct(productId, body);
        if (!updated) {
          return jsonResponse(404, { detail: "Product not found" });
        }
        return jsonResponse(200, updated);
      }

      if (method === "DELETE") {
        const deleted = await deleteProduct(productId);
        if (!deleted) {
          return jsonResponse(404, { detail: "Product not found" });
        }
        return jsonResponse(200, { deleted: true });
      }
    }

    return jsonResponse(404, { detail: "Not found" });
  } catch (err) {
    console.error("Error handling request", err);
    return jsonResponse(500, { detail: "Internal server error" });
  }
};
