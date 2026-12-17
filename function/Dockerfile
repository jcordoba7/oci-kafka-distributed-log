FROM docker.io/library/python:3.12-slim
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /function
RUN pip install --no-cache-dir fdk==0.1.126 oci==2.178.0
COPY func.py .
ENTRYPOINT ["/usr/local/bin/fdk", "/function/func.py", "handler"]
