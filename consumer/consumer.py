import base64
import hashlib
import json
import os
import signal
import time

import oci
from confluent_kafka import Consumer, KafkaException

running = True


def stop(*_):
    global running
    running = False


def log(event, **data):
    print(json.dumps(dict(event=event, **data)), flush=True)


def credentials():
    signer = oci.auth.signers.get_resource_principals_signer()
    vault = oci.secrets.SecretsClient({"region": os.environ["DEPLOY_REGION"]}, signer=signer)
    bundle = vault.get_secret_bundle(os.environ["CONSUMER_SECRET_ID"], stage="CURRENT")
    return json.loads(base64.b64decode(bundle.data.secret_bundle_content.content))


def handle(msg):
    raw = msg.value()
    doc = json.loads(raw)
    if not isinstance(doc, dict) or not isinstance(doc.get("Id"), str) or not doc["Id"]:
        raise ValueError("invalid Id")
    if msg.key() != doc["Id"].encode("utf-8"):
        raise ValueError("invalid key")
    log("received", topic=msg.topic(), partition=msg.partition(), offset=msg.offset(),
        key=doc["Id"], fields=len(doc), sha256=hashlib.sha256(raw).hexdigest())
    return raw, doc["Id"]


def invoke(client, raw, key):
    result = client.invoke_function(os.environ["FUNCTION_ID"], invoke_function_body=raw,
                                    fn_invoke_type="sync")
    receipt = json.loads(result.data.content)
    if (result.status != 200 or receipt.get("Id") != key or receipt.get("bytes") != len(raw)
            or receipt.get("sha256") != hashlib.sha256(raw).hexdigest()):
        raise RuntimeError("Function receipt mismatch")
    log("function_verified", call_id=receipt["call_id"], sha256=receipt["sha256"])


def process(consumer, client, msg):
    try:
        raw, key = handle(msg)
    except (ValueError, TypeError):
        log("rejected", partition=msg.partition(), offset=msg.offset())
    else:
        invoke(client, raw, key)
    offsets = consumer.commit(message=msg, asynchronous=False)
    if any(tp.error for tp in offsets):
        raise RuntimeError("commit failed")
    log("committed", partition=msg.partition(), next_offset=msg.offset() + 1)


def consume():
    auth = credentials()
    client = oci.functions.FunctionsInvokeClient(
        {"region": os.environ["DEPLOY_REGION"]}, signer=oci.auth.signers.get_resource_principals_signer(),
        service_endpoint=os.environ["FUNCTION_ENDPOINT"], timeout=(10, 65))
    consumer = Consumer({
        "bootstrap.servers": os.environ["KAFKA_BOOTSTRAP"],
        "group.id": os.environ["KAFKA_GROUP_ID"],
        "client.id": "eventlog-consumer",
        "security.protocol": "SASL_SSL",
        "sasl.mechanism": "SCRAM-SHA-512",
        "sasl.username": auth["username"],
        "sasl.password": auth["password"],
        "auto.offset.reset": "earliest",
        "enable.auto.commit": False,
        "enable.auto.offset.store": False,
        "error_cb": lambda e: log("kafka_error", code=e.name()),
    })
    try:
        consumer.subscribe([os.environ["KAFKA_TOPIC"]],
                           on_assign=lambda _, ps: log("assigned", partitions=[p.partition for p in ps]))
        while running:
            msg = consumer.poll(1)
            if msg is None:
                continue
            if msg.error():
                raise KafkaException(msg.error())
            process(consumer, client, msg)
    finally:
        consumer.close()


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    while running:
        try:
            consume()
        except Exception as exc:
            log("retry", error=type(exc).__name__, status=getattr(exc, "status", None),
                code=getattr(exc, "code", None))
            time.sleep(10)
