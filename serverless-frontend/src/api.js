// src/api.js

const BASE_URL = process.env.REACT_APP_API_BASE_URL;

if (!BASE_URL) {
  console.warn("REACT_APP_API_BASE_URL is not set");
}

async function request(path, options = {}) {
  const res = await fetch(`${BASE_URL}${path}`, {
    headers: {
      "Content-Type": "application/json",
      ...(options.headers || {}),
    },
    ...options,
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`HTTP ${res.status}: ${text}`);
  }

  return res.json();
}

export const api = {
  // FastAPI + RDS users
  getUsers: () => request("/users"),
  createUser: (data) =>
    request("/users", {
      method: "POST",
      body: JSON.stringify(data),
    }),

  // Node + DynamoDB products
  getProducts: () => request("/products"),
  createProduct: (data) =>
    request("/products", {
      method: "POST",
      body: JSON.stringify(data),
    }),
};
