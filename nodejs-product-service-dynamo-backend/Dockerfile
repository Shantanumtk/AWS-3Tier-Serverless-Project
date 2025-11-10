FROM public.ecr.aws/lambda/nodejs:20

WORKDIR /var/task

COPY package.json .
RUN npm install --only=production

COPY src ./src

CMD ["src/handler.handler"]
