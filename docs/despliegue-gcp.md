# Despliegue en Google Cloud

Cloud Run + Artifact Registry + Secret Manager, compilado con Cloud Build (`cloudbuild.yaml`).

El sitio no tiene base de datos, archivos subidos, sesiones ni colas, así que no usa Cloud SQL,
Cloud Storage ni conector VPC. Lo único sensible es el token de PortalDEB, que se necesita en dos
momentos:

1. **Build:** `pnpm build` consulta PortalDEB y escribe los datos en el HTML (SEO y respaldo).
2. **Ejecución:** el proxy `src/pages/api/*` añade el token a las peticiones de las islas.

Por eso el mismo secreto lo leen Cloud Build y la cuenta de servicio de Cloud Run.

## Recursos que hay que crear

Ejemplo con estas variables (cámbialas):

```bash
PROJECT_ID=mi-proyecto
REGION=us-central1
REPO=arboles                      # repositorio de Artifact Registry
SERVICE=arboles-el-salvador       # servicio de Cloud Run
RUN_SA=run-arboles                # cuenta de servicio del servicio
SECRET=arboles-portaldeb-token    # secreto con el token de PortalDEB
```

### 1. APIs

```bash
gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com \
  secretmanager.googleapis.com compute.googleapis.com cloudscheduler.googleapis.com --project $PROJECT_ID
```

### 2. Artifact Registry

```bash
gcloud artifacts repositories create $REPO --repository-format=docker --location=$REGION --project $PROJECT_ID
```

Conviene añadir una política de limpieza (por ejemplo, conservar las 10 imágenes más recientes),
porque la recompilación diaria crea una imagen nueva cada día.

### 3. Secreto con el token

El token se emite en PortalDEB (Admin > Clientes API, ability `arboles:read`). Se carga desde la
entrada estándar para que no quede en el historial de la terminal ni en un archivo:

```bash
gcloud secrets create $SECRET --replication-policy=automatic --project $PROJECT_ID
read -rs TOKEN && printf %s "$TOKEN" | gcloud secrets versions add $SECRET --data-file=- --project $PROJECT_ID; unset TOKEN
```

Solo el token va en Secret Manager. `PORTALDEB_URL`, `SITE_URL` y `PUBLIC_PROTOTIPO` no son secretos:
van como sustituciones de Cloud Build.

### 4. Cuenta de servicio de Cloud Run

Solo necesita leer el secreto:

```bash
gcloud iam service-accounts create $RUN_SA --display-name="Cloud Run - Árboles para El Salvador" --project $PROJECT_ID
gcloud secrets add-iam-policy-binding $SECRET --project $PROJECT_ID \
  --member=serviceAccount:$RUN_SA@$PROJECT_ID.iam.gserviceaccount.com --role=roles/secretmanager.secretAccessor
```

### 5. Permisos de la cuenta que ejecuta Cloud Build

Es la cuenta configurada para Cloud Build: en proyectos nuevos, la cuenta de servicio predeterminada de
Compute Engine (`PROJECT_NUMBER-compute@developer.gserviceaccount.com`); en los antiguos,
`PROJECT_NUMBER@cloudbuild.gserviceaccount.com`. Necesita:

| Rol                                  | Para qué                                        |
| ------------------------------------ | ----------------------------------------------- |
| `roles/artifactregistry.writer`      | Subir la imagen (en el repositorio)             |
| `roles/run.admin`                    | Desplegar el servicio y permitir acceso público |
| `roles/iam.serviceAccountUser`       | Desplegar como `$RUN_SA` (sobre esa cuenta)     |
| `roles/secretmanager.secretAccessor` | Leer el token en el build (sobre el secreto)    |
| `roles/logging.logWriter`            | Escribir los logs (`CLOUD_LOGGING_ONLY`)        |

### 6. Balanceador de carga

El servicio se despliega con `--ingress=internal-and-cloud-load-balancing`: la URL `*.run.app` no responde
desde Internet y solo se entra por un balanceador HTTPS externo. Hace falta:

- un NEG serverless que apunte al servicio de Cloud Run,
- un servicio de backend con ese NEG (aquí se puede activar Cloud CDN y Cloud Armor),
- un mapa de URL, un proxy HTTPS con certificado gestionado para `reforestacion.ambiente.gob.sv`,
  una IP estática y la regla de reenvío en el puerto 443 (y la redirección de 80 a 443),
- el registro DNS `A` del dominio apuntando a esa IP.

Si el MARN ya tiene un balanceador compartido (como el del Portal DEB), basta con añadir el NEG como
backend y una regla de host en su mapa de URL.

El sitio no genera URL absolutas a partir de la petición (usa `SITE_URL` al compilar), así que no
necesita configurar proxies de confianza detrás del balanceador.

## Desplegar

Desde la raíz del repo:

```bash
gcloud builds submit --config cloudbuild.yaml --project $PROJECT_ID --region $REGION \
  --substitutions=_PROJECT_ID=$PROJECT_ID,_REGION=$REGION,_ARTIFACT_REPO=$REPO,_SERVICE_NAME=$SERVICE,_SERVICE_ACCOUNT=$RUN_SA@$PROJECT_ID.iam.gserviceaccount.com,_SECRET_TOKEN=$SECRET
```

Sustituciones:

| Sustitución                 | Obligatoria | Por defecto                                     | Descripción                                        |
| --------------------------- | ----------- | ----------------------------------------------- | -------------------------------------------------- |
| `_PROJECT_ID`               | sí          |                                                 | Proyecto de GCP                                    |
| `_ARTIFACT_REPO`            | sí          |                                                 | Repositorio de Artifact Registry                   |
| `_SERVICE_ACCOUNT`          | sí          |                                                 | Correo de la cuenta de servicio de Cloud Run       |
| `_SECRET_TOKEN`             | sí          |                                                 | Nombre del secreto con el token de PortalDEB       |
| `_REGION`                   | no          | `us-central1`                                   | Región de Artifact Registry y Cloud Run            |
| `_ARTIFACT_REPO_IMAGE_NAME` | no          | `arboles-el-salvador`                           | Nombre de la imagen                                |
| `_SERVICE_NAME`             | no          | `arboles-el-salvador`                           | Servicio de Cloud Run                              |
| `_PORTALDEB_URL`            | no          | `https://portaldeb.marn.gob.sv`                 | URL de PortalDEB, sin barra final                  |
| `_SITE_URL`                 | no          | vacío (`https://reforestacion.ambiente.gob.sv`) | Dominio público del sitio                          |
| `_PUBLIC_PROTOTIPO`         | no          | `true`                                          | `false` en producción: quita el aviso y el noindex |

Para desplegar desde GitHub, crea un disparador de Cloud Build conectado al repo (rama `main`) con las
mismas sustituciones.

## Recompilación diaria

Los datos de PortalDEB que van en el HTML se fijan al compilar. Las islas los refrescan en el navegador
a través del proxy, pero el HTML (lo que leen los buscadores) solo cambia si se compila de nuevo. En
GitHub Pages esto lo hace el `cron` de `.github/workflows/deploy.yml`; en GCP:

1. Crea un disparador de Cloud Build **manual** (o el mismo de `main`) con las sustituciones anteriores.
2. Crea un trabajo de Cloud Scheduler que lo ejecute a las 06:00 hora de El Salvador:

```bash
gcloud scheduler jobs create http arboles-recompilar-diario --project $PROJECT_ID --location $REGION \
  --schedule="0 6 * * *" --time-zone="America/El_Salvador" \
  --uri="https://cloudbuild.googleapis.com/v1/projects/$PROJECT_ID/locations/$REGION/triggers/ID_DEL_DISPARADOR:run" \
  --http-method=POST --message-body='{"branchName":"main"}' \
  --oauth-service-account-email=CUENTA_CON_ROL_cloudbuild.builds.editor@$PROJECT_ID.iam.gserviceaccount.com
```

El `Dockerfile` recibe el `$BUILD_ID` de Cloud Build para no reutilizar de la caché la capa de
compilación: sin eso, al no cambiar el código se publicarían los datos de la compilación anterior.

## Rotar el token

1. Añade la versión nueva del secreto (paso 3).
2. Lanza Cloud Build: el build usa la versión nueva y el despliegue crea una revisión que también la lee.
   Cloud Run solo lee el secreto al arrancar cada instancia, así que sin un despliegue nuevo las
   instancias en marcha siguen con el token anterior.
3. Revoca el token anterior en PortalDEB.

Si el token es inválido o fue revocado, el build falla a propósito (no se publica el sitio vacío) y el
servicio sigue con la revisión anterior.

## Probar la imagen en local

```bash
docker build --secret id=portaldeb_token,env=PORTALDEB_TOKEN -t arboles .
docker run --rm -p 8080:8080 -e PORTALDEB_TOKEN arboles
```

Sin token se puede comprobar la imagen apuntando a una URL inalcanzable: el build lo trata como un fallo
pasajero y genera las páginas sin datos, y `/api/*` responde 502.

```bash
PORTALDEB_TOKEN=x docker build --secret id=portaldeb_token,env=PORTALDEB_TOKEN \
  --build-arg PORTALDEB_URL=http://127.0.0.1:9 -t arboles .
```

## Revisar

- Logs: `gcloud run services logs read $SERVICE --region $REGION --project $PROJECT_ID`. Los errores
  del proxy aparecen con el prefijo `[portaldeb]`.
- Volver a una revisión anterior:
  `gcloud run services update-traffic $SERVICE --to-revisions=REVISION=100 --region $REGION`.
