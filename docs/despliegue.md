# Despliegue y verificación

Usa un compartimento dedicado. El grupo dinámico externo se llama `eventlog-ci`. Elige una región con Kafka 4.0, Functions, Container Instances y los shapes de la plantilla. Los comandos de ejemplo usan Bash y Podman para Linux amd64.

## 1. Recursos previos

Crea en el compartimento dos repositorios **privados** de OCIR llamados `eventlog/consumer` y `eventlog/verify-event`. Define el grupo dinámico `eventlog-ci` con la regla siguiente, sustituyendo el marcador por el OCID del compartimento.

```text
ALL {resource.type='computecontainerinstance', resource.compartment.id='<COMPARTMENT_OCID>'}
```

En el compartimento configura la lectura de la imagen del consumidor.

```text
Allow dynamic-group eventlog-ci to read repos in compartment id <COMPARTMENT_OCID> where target.repo.name='eventlog/consumer'
```

En Vault crea una clave AES de 256 bits y tres secretos manuales. Reserva uno para el administrador generado por Kafka. Guarda los otros dos con el formato JSON `{"username":"eventlog-consumer","password":"<valor aleatorio>"}` y el equivalente para `eventlog-producer`. Usa valores diferentes y conserva solo el OCID del secreto de consumo en Terraform. No guardes los valores en el repositorio.

## 2. Construir y publicar las imágenes

Desde la raíz, indica el host de OCIR en la región del stack, el namespace y el usuario de tu dominio. Usa el token de autenticación únicamente en el prompt de login.

```bash
export OCIR_HOST=bog.ocir.io
export NS="$(oci os ns get --query data --raw-output)"
export OCIR_USER='Default/usuario'
podman login "$OCIR_HOST" -u "$NS/$OCIR_USER"
podman build --platform linux/amd64 -t "$OCIR_HOST/$NS/eventlog/consumer:1.1.0" consumer
podman build --platform linux/amd64 -t "$OCIR_HOST/$NS/eventlog/verify-event:1.1.0" function
podman push "$OCIR_HOST/$NS/eventlog/consumer:1.1.0"
podman push "$OCIR_HOST/$NS/eventlog/verify-event:1.1.0"
podman logout "$OCIR_HOST"
```

## 3. Resource Manager

[Descarga el ZIP de Terraform](https://raw.githubusercontent.com/jcordoba7/oci-kafka-distributed-log/main/docs/terraform.zip?v=1.2.0) y súbelo a OCI Resource Manager al crear el stack. Si modificas la configuración, genera un nuevo ZIP.

Empaqueta el contenido de `terraform/` con los archivos en la raíz del ZIP. También puedes conectar el repositorio y seleccionar `terraform` como directorio de trabajo.

```bash
(cd terraform && zip ../stack.zip *.tf schema.yaml)
```

Configura `compartment_ocid`, `region`, `ocir_host`, `consumer_secret_id` y `ssh_public_key`. El formulario permite dimensionar VM, brokers y cada consumidor. Ejecuta Plan, revisa los recursos y aplica el plan en un entorno nuevo.

Terraform aprovisiona VCN, cuatro subredes, gateways, VM, clúster Kafka, instancias consumidoras, aplicación y función, Logging, bucket versionado y políticas para la integración. Los permisos de la función se limitan a escribir bajo `facturas/`. El consumidor usa Resource Principal para leer su secreto e invocar la función. Las políticas vinculadas al OCID pueden tardar en propagarse. El consumidor reintentará hasta completar el siguiente paso.

### Nombres de recursos

En **Nombres de recursos**, elige `resource_prefix` (proyecto) y `resource_suffix` (organización). El stack agrega los guiones automáticamente. Usa letras minúsculas y números, hasta 12 caracteres por campo. Empieza el prefijo por una letra.

| Recurso | Valores iniciales | Prefijo `docs` y sufijo `acme` |
|---|---|---|
| VCN | `eventlog-org` | `docs-acme` |
| VM | `eventlog-producer-org` | `docs-producer-acme` |
| Kafka | `eventlog-kafka-demo-org` | `docs-kafka-demo-acme` |
| Segunda instancia | `eventlog-consumer-2-org` | `docs-consumer-2-acme` |
| Función | `eventlog-verify-event-org` | `docs-verify-event-acme` |
| Bucket | `eventlog-archive-org` | `docs-archive-acme` |

Deja `bucket_name` vacío para generar el nombre o indica un nombre exacto disponible. El output `bucket_name`, la función y la política de escritura usan el mismo valor efectivo.

Los campos afectan los nombres de recursos creados por Terraform. Las etiquetas DNS, los repositorios OCIR, el grupo dinámico externo, el tópico, el grupo de consumo y los usuarios Kafka conservan sus identificadores para mantener la compatibilidad con los scripts.

**Stacks anteriores a 1.2.0.** Para conservar los nombres existentes, usa `resource_prefix = "eventlog"`, pasa explícitamente `resource_suffix = ""` y conserva el nombre actual del bucket. Si el formulario omite campos vacíos, comprueba las variables efectivas antes de aplicar. Cambiar nombres puede reemplazar recursos. Detén el despliegue si el Plan propone reemplazos inesperados, especialmente del bucket.

### Tamaño del grupo y actualización

Elige `consumer_count` entre 1 y 3. Con los valores predeterminados se aprovisionan 3 instancias de 1 OCPU y 8 GB cada una (3 OCPU y 24 GB en total). Cada una recibe permisos específicos sobre la función y el secreto. El output `consumer_ids` contiene todos los OCID y `consumer_id` conserva el de la primera instancia.

Si actualizas desde la versión de un consumidor, conserva los valores anteriores de `ci_ram_gb` y `ci_ocpus` para evitar redimensionar la primera instancia. El bloque `moved` traslada su dirección a `consumer[0]`. Al pasar de una a tres con los demás parámetros sin cambios, revisa que el Plan agregue dos instancias, actualice la política y conserve el clúster y la primera instancia. Si solo cambias el número de consumidores, omite la reconfiguración de credenciales de Kafka del paso 4.

La VM no admite SSH entrante por defecto. Usa acceso administrativo autorizado o una estación con acceso privado al bootstrap. No abras el puerto 22 a Internet. Si un Apply falla por tiempo de espera, comprueba el Work Request y el estado real antes de autorizar cualquier reemplazo.

## 4. Kafka y autenticación

Concede al servicio Kafka los permisos para habilitar el superusuario. Sustituye los marcadores.

```text
Allow service rawfka to read secrets in compartment id <COMPARTMENT_OCID>
Allow service rawfka to {SECRET_UPDATE} in compartment id <COMPARTMENT_OCID> where target.secret.id='<ADMIN_SECRET_OCID>'
Allow service rawfka to use secrets in compartment id <COMPARTMENT_OCID> where all {request.operation='UpdateSecret',target.secret.id='<ADMIN_SECRET_OCID>'}
```

En el clúster habilita SASL/SCRAM con el secreto administrativo. Espera a que termine la operación y consulta la versión CURRENT que genera el servicio. Usa el endpoint `saslext` del output `kafka_endpoints` en el puerto 9092.

En un equipo con acceso al broker y una terminal interactiva, ejecuta desde la raíz:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install confluent-kafka==2.11.1
export KAFKA_BOOTSTRAP='<host-privado>:9092'
python test/configurar_kafka.py
python test/publicar.py test/evento.json
```

El primer script recibe las credenciales administrativas y las contraseñas de Vault por terminal. Crea el tópico si falta, configura SCRAM-SHA-512 y otorga WRITE al productor y READ al consumidor sobre el tópico y su grupo. Volver a ejecutarlo actualiza las credenciales de esos usuarios. El segundo script solo necesita la contraseña del productor. No hay sincronización automática de las rotaciones entre Kafka y Vault.

## 5. Validar y retirar

Revisa el último registro `assigned` de cada contenedor una vez estabilizado el grupo. Con tres consumidores debe aparecer una partición distinta en cada instancia. El conjunto debe cubrir 0, 1 y 2. Para probar el paralelismo publica eventos con diferentes claves y títulos, y busca cada clave en la instancia que recibió su partición.

1. Anota partición, offset y SHA-256 que devuelve el productor.
2. En los logs del contenedor busca la misma clave, `function_verified` y el siguiente offset confirmado.
3. Busca `object_stored` en el log `eventlog-invocations-org` (ajusta el prefijo y el sufijo según tu despliegue). La indexación puede tardar unos minutos.
4. Descarga el objeto en un directorio de pruebas y compara los bytes.

```bash
oci os object get --bucket-name "$BUCKET_NAME" --name 'facturas/Factura de ejemplo.JSON' --file resultado.json
cmp test/evento.json resultado.json
```

Define `BUCKET_NAME` con el valor del output `bucket_name` antes de descargar. Si la comparación termina con código cero, el contenido es idéntico.

Para retirar el entorno revisa las versiones del bucket y conserva los datos necesarios antes de preparar un Destroy. Revisa también los recursos creados por separado, incluidos Vault, repositorios, grupo dinámico y políticas externas.
