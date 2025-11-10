// src/App.js

import React, { useEffect, useState } from "react";
import { api } from "./api";

function App() {
  const [users, setUsers] = useState([]);
  const [products, setProducts] = useState([]);

  const [loadingUsers, setLoadingUsers] = useState(false);
  const [loadingProducts, setLoadingProducts] = useState(false);

  const [userForm, setUserForm] = useState({ name: "", email: "" });
  const [productForm, setProductForm] = useState({
    name: "",
    description: "",
    price: "",
  });

  const [error, setError] = useState(null);

  const backendUrl = process.env.REACT_APP_API_BASE_URL;

  // ---- Loaders ----
  const loadUsers = async () => {
    try {
      setLoadingUsers(true);
      const data = await api.getUsers();
      setUsers(data);
    } catch (e) {
      setError(e.message);
    } finally {
      setLoadingUsers(false);
    }
  };

  const loadProducts = async () => {
    try {
      setLoadingProducts(true);
      const data = await api.getProducts();
      setProducts(data);
    } catch (e) {
      setError(e.message);
    } finally {
      setLoadingProducts(false);
    }
  };

  useEffect(() => {
    loadUsers();
    loadProducts();
  }, []);

  // ---- Handlers ----
  const handleCreateUser = async (e) => {
    e.preventDefault();
    setError(null);
    try {
      await api.createUser(userForm);
      setUserForm({ name: "", email: "" });
      await loadUsers();
    } catch (e) {
      setError(e.message);
    }
  };

  const handleCreateProduct = async (e) => {
    e.preventDefault();
    setError(null);
    try {
      const priceNum = parseFloat(productForm.price);
      await api.createProduct({
        name: productForm.name,
        description: productForm.description,
        price: priceNum,
      });
      setProductForm({ name: "", description: "", price: "" });
      await loadProducts();
    } catch (e) {
      setError(e.message);
    }
  };

  // ---- UI ----
  return (
    <div className="min-h-screen p-6 bg-slate-100">
      <div className="max-w-6xl mx-auto space-y-6">
        {/* Header */}
        <header className="flex items-center justify-between">
          <div>
            <h1 className="text-2xl font-bold">
              Serverless 3-Tier Demo Dashboard
            </h1>
            <p className="text-sm text-slate-600">
              FastAPI + RDS (Users) · Node.js + DynamoDB (Products) · API
              Gateway · Lambda · Cognito
            </p>
          </div>
          <span className="text-[11px] bg-emerald-100 text-emerald-700 px-3 py-1 rounded-full max-w-xs truncate">
            Backend: {backendUrl}
          </span>
        </header>

        {/* Error banner */}
        {error && (
          <div className="bg-red-100 text-red-700 px-4 py-2 rounded-md text-sm">
            {error}
          </div>
        )}

        {/* Two-column layout */}
        <div className="grid md:grid-cols-2 gap-6">
          {/* Users card */}
          <section className="bg-white rounded-xl shadow p-4 space-y-4">
            <div className="flex items-center justify-between">
              <h2 className="font-semibold text-lg">Users (FastAPI + RDS)</h2>
              <button
                onClick={loadUsers}
                className="text-xs px-3 py-1 rounded border border-slate-300 hover:bg-slate-100"
              >
                Refresh
              </button>
            </div>

            {/* User form */}
            <form
              onSubmit={handleCreateUser}
              className="space-y-2 border-b pb-3 mb-3"
            >
              <div className="grid grid-cols-1 gap-2">
                <input
                  className="border rounded px-2 py-1 text-sm"
                  placeholder="Name"
                  value={userForm.name}
                  onChange={(e) =>
                    setUserForm((f) => ({ ...f, name: e.target.value }))
                  }
                  required
                />
                <input
                  className="border rounded px-2 py-1 text-sm"
                  placeholder="Email"
                  type="email"
                  value={userForm.email}
                  onChange={(e) =>
                    setUserForm((f) => ({ ...f, email: e.target.value }))
                  }
                  required
                />
              </div>
              <button
                type="submit"
                className="text-xs px-3 py-1 rounded bg-blue-600 text-white hover:bg-blue-700"
              >
                Add User
              </button>
            </form>

            {/* User list */}
            {loadingUsers ? (
              <p className="text-sm text-slate-500">Loading users...</p>
            ) : users.length === 0 ? (
              <p className="text-sm text-slate-500">No users found yet.</p>
            ) : (
              <ul className="space-y-1 max-h-64 overflow-auto text-sm">
                {users.map((u) => (
                  <li
                    key={u.id}
                    className="flex justify-between items-center border-b pb-1"
                  >
                    <div>
                      <div className="font-medium">{u.name}</div>
                      <div className="text-xs text-slate-500">{u.email}</div>
                    </div>
                    <span className="text-[10px] bg-slate-100 text-slate-600 px-2 py-0.5 rounded-full">
                      id: {u.id}
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </section>

          {/* Products card */}
          <section className="bg-white rounded-xl shadow p-4 space-y-4">
            <div className="flex items-center justify-between">
              <h2 className="font-semibold text-lg">
                Products (Node + DynamoDB)
              </h2>
              <button
                onClick={loadProducts}
                className="text-xs px-3 py-1 rounded border border-slate-300 hover:bg-slate-100"
              >
                Refresh
              </button>
            </div>

            {/* Product form */}
            <form
              onSubmit={handleCreateProduct}
              className="space-y-2 border-b pb-3 mb-3"
            >
              <div className="grid grid-cols-1 gap-2">
                <input
                  className="border rounded px-2 py-1 text-sm"
                  placeholder="Product name"
                  value={productForm.name}
                  onChange={(e) =>
                    setProductForm((f) => ({ ...f, name: e.target.value }))
                  }
                  required
                />
                <input
                  className="border rounded px-2 py-1 text-sm"
                  placeholder="Description"
                  value={productForm.description}
                  onChange={(e) =>
                    setProductForm((f) => ({
                      ...f,
                      description: e.target.value,
                    }))
                  }
                  required
                />
                <input
                  className="border rounded px-2 py-1 text-sm"
                  placeholder="Price"
                  type="number"
                  step="0.01"
                  value={productForm.price}
                  onChange={(e) =>
                    setProductForm((f) => ({ ...f, price: e.target.value }))
                  }
                  required
                />
              </div>
              <button
                type="submit"
                className="text-xs px-3 py-1 rounded bg-emerald-600 text-white hover:bg-emerald-700"
              >
                Add Product
              </button>
            </form>

            {/* Product list */}
            {loadingProducts ? (
              <p className="text-sm text-slate-500">Loading products...</p>
            ) : products.length === 0 ? (
              <p className="text-sm text-slate-500">No products found yet.</p>
            ) : (
              <ul className="space-y-1 max-h-64 overflow-auto text-sm">
                {products.map((p) => (
                  <li
                    key={p.productId}
                    className="flex justify-between items-center border-b pb-1"
                  >
                    <div>
                      <div className="font-medium">{p.name}</div>
                      <div className="text-xs text-slate-500">
                        {p.description}
                      </div>
                      <div className="text-xs text-slate-700">
                        ${p.price.toFixed(2)}
                      </div>
                    </div>
                    <span className="text-[10px] bg-slate-100 text-slate-600 px-2 py-0.5 rounded-full">
                      id: {p.productId.slice(0, 8)}…
                    </span>
                  </li>
                ))}
              </ul>
            )}
          </section>
        </div>
      </div>
    </div>
  );
}

export default App;
