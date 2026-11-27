FROM python:3-alpine
WORKDIR /app
COPY northlive_server.py .
ENV PYTHONUNBUFFERED=1 DATA_DIR=/data PORT=8080
VOLUME /data
EXPOSE 8080
HEALTHCHECK --interval=5m --timeout=10s CMD wget -qO- http://127.0.0.1:8080/health || exit 1
CMD ["python3", "-I", "northlive_server.py"]
