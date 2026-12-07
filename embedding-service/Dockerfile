FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 HF_HOME=/models HF_HUB_DISABLE_TELEMETRY=1 HF_HUB_DISABLE_IMPLICIT_TOKEN=1
WORKDIR /service
RUN python -m pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cpu "torch==2.15.0" \
    && python -m pip install --no-cache-dir "sentence-transformers==5.7.0" "transformers==5.25.0" "huggingface-hub==2.5.0" "numpy==2.5.5"

COPY server.py .
EXPOSE 8090
CMD ["python", "server.py", "--host", "0.0.0.0"]
