# Registro distribuido de eventos con Kafka en OCI

Un productor publica JSON en `events.v1`. Tres consumidores Python comparten las tres particiones del tópico. Cada uno se ejecuta en una OCI Container Instance e invoca una función que archiva los bytes originales en un bucket privado con versionado. Este ejemplo usa facturas sintéticas y permite seguir un evento desde la partición de Kafka hasta la versión del objeto.

```mermaid
flowchart LR
    P[Productor Python] -->|Id + JSON| K[Kafka en OCI]
    subgraph G [eventlog-consumer-group]
        C1[Container Instance 1]
        C2[Container Instance 2]
        C3[Container Instance 3]
    end
    K -->|P0| C1
    K -->|P1| C2
    K -->|P2| C3
    V[Vault] -. SCRAM .-> G
    C1 --> F[OCI Functions]
    C2 --> F
    C3 --> F
    F -->|PutObject| B[Object Storage]
    F --> L[OCI Logging]
    F -. SHA-256 .-> G
    G -. Commit .-> K
```

**[Descargar Terraform para OCI Resource Manager (ZIP)](https://raw.githubusercontent.com/jcordoba7/oci-kafka-distributed-log/main/docs/terraform.zip?v=1.2.0)**

![Flujo del evento en Bogotá desde la VM productora hasta Object Storage mediante Kafka, Container Instances y OCI Functions](docs/arquitectura.jpg)

**[Guía de despliegue](docs/despliegue.md)** · [Terraform](terraform/) · [Consumidor](consumer/consumer.py) · [Función](function/func.py) · [Evento sintético](test/evento.json)

## Nombres en Resource Manager

Al cargar el ZIP, abre **Nombres de recursos**. El prefijo `eventlog` y el sufijo `org` generan nombres como `eventlog-producer-org`, `eventlog-consumer-2-org` y `eventlog-archive-org`. Puedes cambiar ambos campos antes del Plan. Para actualizar un stack anterior, revisa primero la [guía de nombres y migración](docs/despliegue.md#nombres-de-recursos).

## Procesamiento en paralelo

La asignación del diagrama es un ejemplo. Kafka distribuye P0, P1 y P2 entre los miembros activos del grupo y puede reasignarlas si alguno se detiene. Cada consumidor espera la respuesta de la función y verifica el comprobante antes de confirmar el offset de un evento válido.

Terraform crea tres instancias por defecto, con 1 OCPU y 8 GB de RAM cada una. Puedes ajustar `consumer_count` entre 1 y 3. El [script de configuración de Kafka](test/configurar_kafka.py) crea el tópico con tres particiones. OCI Functions trabaja bajo demanda, sin Provisioned Concurrency.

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
