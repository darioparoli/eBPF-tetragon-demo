FROM python:3.11-slim
WORKDIR /app
RUN pip install --no-cache-dir flask
COPY vuln_app.py .
EXPOSE 8080
CMD ["python", "vuln_app.py"]
