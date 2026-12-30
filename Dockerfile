FROM python:3.12-slim
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
WORKDIR /app
COPY requirements.txt .
RUN python -m pip install --no-cache-dir -r requirements.txt \
    && useradd --create-home --uid 10001 engine \
    && mkdir data logs config \
    && chown engine:engine data logs config
COPY backend/ backend/
USER engine
EXPOSE 8080
CMD ["python", "backend/main.py", "--once"]
