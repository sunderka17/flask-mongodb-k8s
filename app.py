import os
from datetime import datetime
from urllib.parse import quote_plus

from flask import Flask, request, jsonify
from pymongo import MongoClient

app = Flask(__name__)


def mongo_uri():
    """Build an authenticated URI from env vars; fall back to MONGODB_URI for local use."""
    user = os.environ.get("MONGO_USERNAME")
    password = os.environ.get("MONGO_PASSWORD")
    if not (user and password):
        return os.environ.get("MONGODB_URI", "mongodb://localhost:27017/")
    host = os.environ.get("MONGO_HOST", "mongodb-service")
    port = os.environ.get("MONGO_PORT", "27017")
    return (f"mongodb://{quote_plus(user)}:{quote_plus(password)}"
            f"@{host}:{port}/?authSource=flask_db")


client = MongoClient(mongo_uri())
collection = client.flask_db.data


@app.route("/")
def index():
    return f"Welcome to the Flask app! The current time is: {datetime.now()}"


@app.route("/data", methods=["GET", "POST"])
def data():
    if request.method == "POST":
        payload = request.get_json(silent=True)
        if not isinstance(payload, dict):
            return jsonify({"error": "Send a JSON object"}), 400
        collection.insert_one(payload)
        return jsonify({"status": "Data inserted"}), 201
    return jsonify(list(collection.find({}, {"_id": 0}))), 200


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
