import hashlib
import io
import json
import logging
import os
import base64
from functools import lru_cache

import oci
from fdk import response


@lru_cache(maxsize=1)
def storage():
    signer = oci.auth.signers.get_resource_principals_signer()
    return oci.object_storage.ObjectStorageClient(
        {"region": signer.region}, signer=signer, timeout=(5, 35))


def object_name(doc):
    title = doc.get("DocumentTitle")
    if (not isinstance(title, str) or not title.strip()
            or any(ch in "/\\" or ord(ch) < 32 for ch in title)):
        raise ValueError("Invalid DocumentTitle")
    name = f"facturas/{title}.JSON"
    if len(name.encode("utf-8")) > 1024:
        raise ValueError("Object name too long")
    return name


def handler(ctx, data: io.BytesIO = None):
    raw = data.getvalue() if data else b""
    digest = hashlib.sha256(raw).hexdigest()
    try:
        doc = json.loads(raw)
        if not isinstance(doc, dict) or not isinstance(doc.get("Id"), str) or not doc["Id"]:
            raise ValueError
        name = object_name(doc)
    except (ValueError, UnicodeError):
        return response.Response(ctx, response_data="Invalid event", status_code=400)

    try:
        result = storage().put_object(
            os.environ["BUCKET_NAMESPACE"], os.environ["BUCKET_NAME"], name, raw,
            content_type="application/json", content_length=len(raw),
            content_md5=base64.b64encode(hashlib.md5(raw, usedforsecurity=False).digest()).decode())
    except Exception as exc:
        logging.error("Storage failure call_id=%s type=%s code=%s", ctx.CallID(),
                      type(exc).__name__, getattr(exc, "code", None))
        return response.Response(ctx, response_data="Storage failure", status_code=503)
    receipt = {"event": "object_stored", "Id": doc["Id"], "fields": len(doc),
               "etag": result.headers.get("etag"), "version": result.headers.get("version-id"),
               "bytes": len(raw), "sha256": digest, "call_id": ctx.CallID()}
    encoded = json.dumps(receipt, separators=(",", ":"))
    logging.getLogger().setLevel(logging.INFO)
    logging.info("%s", encoded)
    return response.Response(ctx, response_data=encoded,
                             headers={"Content-Type": "application/json"})
