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
