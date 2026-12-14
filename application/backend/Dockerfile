FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY orderly ./orderly
COPY migrations ./migrations
COPY seed_images ./seed_images
COPY load_secrets.py .

# Never run as root inside the container.
RUN useradd --create-home --uid 10001 appuser
USER appuser

EXPOSE 8000
# Same image, three commands: api (default), worker, and the one-off migrate task.
ENTRYPOINT ["python", "/app/load_secrets.py"]
CMD ["uvicorn", "orderly.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers", "--forwarded-allow-ips", "*"]
