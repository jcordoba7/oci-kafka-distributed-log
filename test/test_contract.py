import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

root = Path(__file__).resolve().parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location("subject", root / name)
    module = importlib.util.module_from_spec(spec)
    with patch.dict(sys.modules, {"fdk": Mock(), "oci": Mock(), "confluent_kafka": Mock()}):
        spec.loader.exec_module(module)
    return module


class Contract(unittest.TestCase):
    def setUp(self):
        self.fn = load("function/func.py")
        self.c = load("consumer/consumer.py")
        self.fn.storage = Mock()
        self.fn.storage().put_object.return_value.headers = {}
        self.raw = (root / "test/evento.json").read_bytes()
        self.msg = Mock()
        self.msg.value.return_value = self.raw
        self.msg.key.return_value = b"evt-0001"
        self.msg.topic.return_value = "events.v1"
        self.msg.partition.return_value = self.msg.offset.return_value = 0
        self.ctx = Mock()
        self.ctx.CallID.return_value = "test"

    @patch.dict(os.environ, BUCKET_NAME="example", BUCKET_NAMESPACE="demo", FUNCTION_ID="fn")
    def test_bytes_and_receipt(self):
        raw, key = self.c.handle(self.msg)
        self.fn.handler(self.ctx, io.BytesIO(raw))
        args = self.fn.storage().put_object.call_args.args
        self.assertEqual(args, ("demo", "example", "facturas/Factura de ejemplo.JSON", self.raw))
        receipt = self.fn.response.Response.call_args.kwargs["response_data"]
        self.assertEqual(json.loads(receipt)["sha256"], hashlib.sha256(self.raw).hexdigest())
        client = Mock()
        client.invoke_function.return_value.status = 200
        client.invoke_function.return_value.data.content = receipt
        self.c.invoke(client, raw, key)
        self.assertEqual(client.invoke_function.call_args.kwargs["invoke_function_body"], self.raw)
        with self.assertRaises(RuntimeError):
            self.c.invoke(client, raw + b" ", key)

    def test_bad_key(self):
        self.msg.key.return_value = b"wrong"
        with self.assertRaises(ValueError):
            self.c.handle(self.msg)

    def test_bad_title(self):
        for title in ("", "a/b", "a\\b", None):
            with self.assertRaises(ValueError):
                self.fn.object_name({"DocumentTitle": title})

    @patch.dict(os.environ, BUCKET_NAME="example", BUCKET_NAMESPACE="demo")
    def test_failed_write(self):
        self.fn.storage().put_object.side_effect = RuntimeError
        self.fn.handler(self.ctx, io.BytesIO(self.raw))
        self.assertEqual(self.fn.response.Response.call_args.kwargs["status_code"], 503)

    @patch.dict(os.environ, FUNCTION_ID="fn")
    def test_no_commit_after_failed_invocation(self):
        client, consumer = Mock(), Mock()
        client.invoke_function.side_effect = TimeoutError
        with self.assertRaises(TimeoutError):
            self.c.process(consumer, client, self.msg)
        consumer.commit.assert_not_called()
