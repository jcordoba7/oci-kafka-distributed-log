"""Publica el archivo original con Id como clave Kafka."""
from getpass import getpass
from pathlib import Path
import os
import hashlib
import json
import sys

from confluent_kafka import Producer

body = (Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).with_name("evento.json")).read_bytes()
doc = json.loads(body)
title = doc["DocumentTitle"]
if (not isinstance(title, str) or not title.strip() or any(ch in "/\\" or ord(ch) < 32 for ch in title)
        or len(f"facturas/{title}.JSON".encode()) > 1024 or not isinstance(doc["Id"], str) or not doc["Id"]):
    raise SystemExit("Revisa Id y DocumentTitle.")
key = doc["Id"].encode("utf-8")
producer = Producer({
    "bootstrap.servers": os.environ["KAFKA_BOOTSTRAP"],
    "security.protocol": "SASL_SSL",
    "sasl.mechanism": "SCRAM-SHA-512",
    "sasl.username": "eventlog-producer",
    "sasl.password": getpass("Contraseña del productor: "),
    "acks": "all",
    "message.timeout.ms": 45000,
    "enable.idempotence": False,
})
receipts = []


def delivered(error, message):
    if error:
        print(error.name(), file=sys.stderr)
        return
    receipts.append(dict(topic=message.topic(), partition=message.partition(),
                         offset=message.offset(), key=key.decode(),
                         sha256=hashlib.sha256(body).hexdigest()))


producer.produce("events.v1", key=key, value=body, on_delivery=delivered)
if producer.flush(50) or not receipts:
    raise SystemExit("Sin confirmación del broker")
print(json.dumps(receipts[0]))
