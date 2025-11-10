# Dockerfile (for AWS Lambda container image)

FROM public.ecr.aws/lambda/python:3.11

# Install dependencies
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy application code
COPY app/ ./app

# Command for Lambda: module.path.to.handler
# handler is defined in app/main.py as "handler = Mangum(app)"
CMD ["app.main.handler"]
