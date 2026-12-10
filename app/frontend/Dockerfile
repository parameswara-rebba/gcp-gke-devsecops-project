FROM nginxinc/nginx-unprivileged:1.29-alpine
# Apply OS security fixes, then drop back to the unprivileged nginx user
USER root
RUN apk upgrade --no-cache
USER 101
# The nginx image runs envsubst on /etc/nginx/templates/*.template at startup
ENV BACKEND_URL=http://backend:5000
COPY nginx.conf /etc/nginx/templates/default.conf.template
COPY index.html /usr/share/nginx/html/index.html
EXPOSE 8080
