# liquidGL demo site (index.html + demos/) served as static files.
# Deployed to DivergentDevs by .divergentdevs/installer. Paths in the pages are
# root-absolute (/scripts, /assets), so the repo root is the web root.
FROM nginx:alpine
COPY deploy/nginx.conf /etc/nginx/conf.d/default.conf
COPY index.html /usr/share/nginx/html/
COPY demos   /usr/share/nginx/html/demos
COPY scripts /usr/share/nginx/html/scripts
COPY assets  /usr/share/nginx/html/assets
