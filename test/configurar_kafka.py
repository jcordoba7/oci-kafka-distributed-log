"""Ejecutar una vez con acceso administrativo desde la red privada."""
import os
from getpass import getpass

from confluent_kafka.admin import (
    AdminClient, NewTopic, ResourceType, ResourcePatternType, AclBinding,
    AclOperation, AclPermissionType, UserScramCredentialUpsertion,
    ScramCredentialInfo, ScramMechanism,
)

topic = "events.v1"
group = "eventlog-consumer-group"
admin = AdminClient({
    "bootstrap.servers": os.environ["KAFKA_BOOTSTRAP"],
    "security.protocol": "SASL_SSL",
    "sasl.mechanism": "SCRAM-SHA-512",
    "sasl.username": input("Usuario administrador de Kafka: ").strip(),
    "sasl.password": getpass("Contraseña del administrador: "),
})


def wait(futures):
    for future in futures.values():
        future.result(60)


meta = admin.list_topics(timeout=30)
if topic not in meta.topics:
    wait(admin.create_topics([NewTopic(topic, 3, 1, config={"retention.ms": "86400000"})]))
elif len(meta.topics[topic].partitions) != 3:
    raise SystemExit("events.v1 debe tener 3 particiones. Revisa el tópico antes de configurar credenciales.")
users = ["eventlog-producer", "eventlog-consumer"]
passwords = [getpass(f"Contraseña guardada en Vault para {u}: ") for u in users]
if not all(passwords) or passwords[0] == passwords[1]:
    raise SystemExit("Usa contraseñas distintas y no vacías.")
wait(admin.alter_user_scram_credentials([
    UserScramCredentialUpsertion(user, ScramCredentialInfo(
        ScramMechanism.SCRAM_SHA_512, 8192), password.encode())
    for user, password in zip(users, passwords)
]))
rules = [
    (users[0], ResourceType.TOPIC, topic, AclOperation.WRITE),
    (users[1], ResourceType.TOPIC, topic, AclOperation.READ),
    (users[1], ResourceType.GROUP, group, AclOperation.READ),
]
wait(admin.create_acls([
    AclBinding(kind, name, ResourcePatternType.LITERAL, "User:" + user,
               "*", action, AclPermissionType.ALLOW)
    for user, kind, name, action in rules
]))
print("Tópico, credenciales SCRAM y ACL configurados.")
