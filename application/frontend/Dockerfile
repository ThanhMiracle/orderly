# Build the React app, then serve it with nginx (which also routes /api and /media).
FROM node:22-alpine AS build
WORKDIR /web
COPY package*.json ./
RUN npm ci
COPY . .
ARG VITE_APP_ENV
RUN npm run build

FROM nginx:stable-alpine
# Update Alpine runtime packages, including the BusyBox package family.
RUN apk upgrade --no-cache

ENV MEDIA_PROXY_PASS=http://s3:4566/orderly-media/media/
COPY nginx.conf /etc/nginx/templates/default.conf.template
COPY --from=build /web/dist /srv/site
