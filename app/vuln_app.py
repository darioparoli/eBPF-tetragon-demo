"""
vuln_app.py – deliberately insecure Flask app that simulates an RCE
vulnerability (like Log4Shell or Apache Struts CVE).

The /exec endpoint blindly runs whatever command is passed in the
query-string parameter 'cmd'.  This is the initial-access vector.

THIS IS INTENTIONALLY VULNERABLE – for educational demo purposes only.
"""
from flask import Flask, request
import subprocess, os

app = Flask(__name__)

@app.route("/")
def index():
    return (
        "<h2>Acme Web App v1.0</h2>"
        "<p>Endpoint <code>/exec?cmd=&lt;command&gt;</code> available.</p>"
    )

@app.route("/exec")
def rce():
    """Simulated Remote Code Execution endpoint (Log4j / Struts style)."""
    cmd = request.args.get("cmd", "id")
    try:
        result = subprocess.check_output(
            cmd, shell=True, stderr=subprocess.STDOUT, timeout=10
        )
        return result.decode(errors="replace"), 200
    except subprocess.CalledProcessError as e:
        return e.output.decode(errors="replace"), 500
    except Exception as e:
        return str(e), 500

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
