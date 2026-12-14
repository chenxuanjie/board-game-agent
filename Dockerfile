# Packages prebuilt Flutter Web output (build/web/) into a layered non-root Nginx image.
FROM python:3.13-slim@sha256:2d44738ebf4ce5f63b9d9ea871e9c7cfdc0426f7b0c97cac915fd88ded1d86bb AS web-layers
WORKDIR /work
COPY build/web/ /work/web/
COPY scripts/prepare-web-layers.py /work/prepare-web-layers.py
RUN python3 /work/prepare-web-layers.py /work/web /work/web-layers

FROM nginx:1.28-alpine@sha256:a8b39bd9cf0f83869a2162827a0caf6137ddf759d50a171451b335cecc87d236 AS runtime
COPY packaging/docker/nginx-main.conf /etc/nginx/nginx.conf
COPY packaging/docker/nginx.conf /opt/board-game-agent/nginx.conf.template
COPY packaging/docker/start-web.sh /opt/board-game-agent/start-web.sh
# Normalize CRLF line endings when built from a Windows checkout.
RUN sed -i 's/\r$//' /opt/board-game-agent/start-web.sh && chmod 0755 /opt/board-game-agent/start-web.sh
# Keep large, rarely changed resources independent from the application bundle.
COPY --link --from=web-layers /work/web-layers/engine/ /usr/share/nginx/html/
COPY --link --from=web-layers /work/web-layers/sync/ /usr/share/nginx/html/
COPY --link --from=web-layers /work/web-layers/pdf/ /usr/share/nginx/html/
COPY --link --from=web-layers /work/web-layers/fonts/ /usr/share/nginx/html/
COPY --link --from=web-layers /work/web-layers/media/ /usr/share/nginx/html/
COPY --link --from=web-layers /work/web-layers/app/ /usr/share/nginx/html/
COPY --link --from=web-layers /work/web-layers/web-etags.map /opt/board-game-agent/web-etags.map
USER 65532:65532
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
    CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1
ENTRYPOINT ["/bin/sh", "/opt/board-game-agent/start-web.sh"]
