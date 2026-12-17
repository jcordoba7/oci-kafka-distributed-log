# Registro distribuido de eventos con Kafka en OCI

Un productor publica JSON en `events.v1`. Un consumidor Python en OCI Container Instances lee cada evento e invoca una función que archiva los bytes originales en un bucket privado con versionado. Este ejemplo usa facturas sintéticas y permite seguir un evento desde la partición de Kafka hasta la versión del objeto.

```mermaid
flowchart LR
    P[Productor Python] -->|Id + JSON| K[Kafka en OCI]
    K -->|events.v1| C[Container Instance]
    V[Vault] -->|SCRAM| C
    C -->|Invocación síncrona| F[OCI Functions]
    F -->|PutObject| B[Object Storage]
    F --> L[OCI Logging]
    F -. SHA-256 .-> C
    C -. Commit .-> K
```

![Flujo del evento en Bogotá desde la VM productora hasta Object Storage mediante Kafka, Container Instances y OCI Functions](docs/arquitectura.jpg)

**[Guía de despliegue](docs/despliegue.md)** · [Terraform](terraform/) · [Consumidor](consumer/consumer.py) · [Función](function/func.py) · [Evento sintético](test/evento.json)

**[Descargar Terraform para OCI Resource Manager (ZIP)](https://github.com/jcordoba7/oci-kafka-distributed-log/raw/refs/heads/main/docs/terraform.zip)**

## Qué demuestra

- **Orden por partición.** El productor usa `Id` como clave UTF-8. Con un particionador y número de particiones constantes, los eventos de la misma clave van a la misma partición. El offset identifica una posición dentro de esa partición.
- **Relectura.** Un grupo nuevo empieza en `earliest`. El grupo `eventlog-consumer-group` retoma su último offset confirmado mientras siga disponible. El tópico retiene mensajes durante 24 horas.
- **Integridad.** La función escribe el cuerpo sin volver a serializarlo. El consumidor compara Id, longitud y SHA-256 del comprobante antes de confirmar un evento válido. El ejemplo produce `facturas/Factura de ejemplo.JSON`.
- **Observabilidad.** Correlaciona `received`, `function_verified` y `committed` del consumidor con `object_stored` en OCI Logging mediante la clave, el hash y el identificador de invocación.

## Pruebas locales

Con Python 3.10 o posterior, desde la raíz del proyecto:

```bash
python -m unittest discover -s test -v
```

Las pruebas simulan Kafka, el SDK de OCI y el FDK. El caso de error de almacenamiento genera un mensaje de error esperado. No requiere credenciales.

## Límites de la demo

El tópico de ejemplo tiene tres particiones y factor de replicación uno. La configuración básica de un broker permite estudiar el modelo de log distribuido, pero carece de redundancia. El archivado admite reintentos y puede generar nuevas versiones si el proceso falla después del PUT y antes del commit. Dos eventos con el mismo título comparten ruta.

El consumidor descarta y confirma mensajes ilegibles o con clave incorrecta. Si la función rechaza un título o falla el almacenamiento, el consumidor reintenta y puede bloquear el progreso. Antes de producción, define reintentos acotados, una cola de errores, idempotencia, monitoreo de retraso y una política de retención para las versiones almacenadas.

El stack es una plantilla para un entorno nuevo. Requiere recursos externos y genera costos en OCI. Revisa el Plan antes de aplicar.
