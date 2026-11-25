# 🚀 GUÍA DE DESPLIEGUE EN PRODUCCIÓN: VPS LINUX (amd64) Y RASPBERRY PI (arm64)

Esta guía explica paso a paso cómo poner en marcha el sistema **POS (Flutter Web PWA + Backend Go + PostgreSQL 16 + Caddy)** en un **VPS Linux** o en una **Raspberry Pi 4 / 5**.

El sistema utiliza la arquitectura moderna de **1 solo subdominio**: el servidor web Caddy sirve la aplicación Flutter Web y al mismo tiempo enruta las peticiones de API (`/api/*` y `/health`) al backend en Go, eliminando completamente los problemas de CORS y gestionando certificados SSL HTTPS automáticamente.

---

## 📑 Tabla de Contenidos
1. [Arquitectura del Sistema](#1-arquitectura-del-sistema)
2. [Requisitos Previos](#2-requisitos-previos)
3. [Paso 1: Configurar DNS o Dominio](#paso-1-configurar-dns-o-dominio)
4. [Paso 2: Compilación de la Aplicación Web](#paso-2-compilación-de-la-aplicación-web)
5. [Paso 3: Despliegue en VPS Linux (amd64)](#paso-3-despliegue-en-vps-linux-amd64)
6. [Paso 4: Despliegue en Raspberry Pi 4 / 5 (arm64)](#paso-4-despliegue-en-raspberry-pi-4--5-arm64)
   - [Opción A: Red Local (Wi-Fi / Ethernet en el local)](#opción-a-red-local-wi-fi--ethernet-en-el-local)
   - [Opción B: Acceso Global con Cloudflare Tunnel (Sin abrir puertos en el módem)](#opción-b-acceso-global-con-cloudflare-tunnel-sin-abrir-puertos-en-el-módem)
7. [Paso 5: Verificación del Sistema y Healthcheck](#paso-5-verificación-del-sistema-y-healthcheck)
8. [Respaldos Automáticos de Base de Datos (PostgreSQL)](#respaldos-automáticos-de-base-de-datos-postgresql)
9. [Preguntas Frecuentes y Solución de Problemas](#preguntas-frecuentes-y-solución-de-problemas)

---

## 1. Arquitectura del Sistema

```
                        [ Internet / Navegadores PWA ]
                                       │
                                       ▼ HTTPS (Puerto 443)
                         ┌───────────────────────────┐
                         │       Caddy Server        │
                         │ (SSL Let's Encrypt Auto)  │
                         └─────────────┬─────────────┘
                                       │
                 ┌─────────────────────┴─────────────────────┐
                 ▼                                           ▼
      [ / (Rutas Virtuales SPA) ]                 [ /api/* y /health ]
      Archivos Estáticos Flutter Web               Backend Go REST API
      (Wasm + SQLite Worker)                                 │
                                                             ▼
                                                    [ PostgreSQL 16 ]
                                                 (Volumen Persistente)
```

- **Un solo origen (`https://pos.tudominio.com`):** La Web y el API comparten protocolo, dominio y puerto. Cero bloqueos CORS en navegadores estrictos (Brave, Chrome Móvil, Safari iOS).
- **Offline-First:** Aunque el servidor se reinicie o caiga internet, la terminal web sigue vendiendo gracias a SQLite local en WebAssembly (`sqlite3.wasm` + `sqflite_sw.js`) y sincroniza al reconectar.

---

## 2. Requisitos Previos

En tu máquina local (Windows):
- Git y Flutter SDK instalados.

En el servidor remoto (VPS o Raspberry Pi):
- Sistema Operativo: Ubuntu 22.04+, Debian 12+, o Raspberry Pi OS (64 bits).
- Docker y Docker Compose instalados:
  ```bash
  # Instalación rápida de Docker oficial en Linux:
  curl -fsSL https://get.docker.com | sh
  sudo usermod -aG docker $USER
  # Cerrar y volver a abrir sesión de terminal
  ```

---

## Paso 1: Configurar DNS o Dominio

Si vas a desplegar en VPS con dominio propio:
1. Accede al panel de tu registrador de dominio (Cloudflare, Namecheap, GoDaddy, Hostinger).
2. Crea un registro de tipo **A**:
   - **Nombre / Host:** `pos` (o el subdominio que prefieras).
   - **Valor / Destino:** La dirección IPv4 pública de tu VPS (ej. `203.0.113.45`).
   - **TTL:** Automático o 5 minutos.
3. Si usas Cloudflare para DNS, pon el proxy en **DNS Only (nube gris)** durante la primera emisión del certificado SSL de Caddy.

---

## Paso 2: Compilación de la Aplicación Web

En tu computadora de desarrollo (Windows):

1. Abre una terminal o haz doble clic en el script:
   ```cmd
   C:\POS\scripts\build_web_release.bat
   ```
2. Selecciona la opción **[1] 1 Solo Subdominio** (Recomendado).
3. El script compilará Flutter Web en modo release y verificará que `sqflite_sw.js`, `sqlite3.wasm` y `manifest.json` estén presentes en `client/build/web/`.
4. Sube los archivos compilados al servidor mediante `scp` o `rsync`:
   ```cmd
   # Para VPS Linux:
   scp -r C:\POS\client\build\web\* usuario@IP_DE_TU_VPS:/var/www/pos/client/build/web/

   # Para Raspberry Pi:
   scp -r C:\POS\client\build\web\* pi@IP_DE_TU_RASPBERRY:/home/pi/pos/client/build/web/
   ```

> 💡 **Tip:** También puedes simplemente subir todo el repositorio `C:\POS\` mediante Git al servidor y compilar allá o copiar la carpeta `build/web`.

---

## Paso 3: Despliegue en VPS Linux (amd64)

1. Conéctate a tu VPS por SSH:
   ```bash
   ssh usuario@IP_DE_TU_VPS
   ```
2. Clona o ubica la carpeta del proyecto en `/var/www/pos` o tu directorio de preferencia:
   ```bash
   sudo mkdir -p /var/www/pos
   cd /var/www/pos
   ```
3. Crea y edita el archivo de entorno `.env`:
   ```bash
   cp .env.example .env
   nano .env
   ```
   Configura las variables críticas:
   ```env
   DOMAIN=pos.tudominio.com
   POSTGRES_USER=pos_user
   POSTGRES_PASSWORD=PonAquiUnaContrasenaMuySegura2026!
   POSTGRES_DB=pos_db
   ALLOWED_ORIGINS=*
   ```
4. Levanta los contenedores con Docker Compose:
   ```bash
   docker compose -f docker-compose.prod.yml up -d --build
   ```
5. ¡Listo! Caddy solicitará automáticamente el certificado SSL gratuito a Let's Encrypt. Abre en tu navegador `https://pos.tudominio.com` y verás el POS cargando de inmediato con candado verde.

---

## Paso 4: Despliegue en Raspberry Pi 4 / 5 (arm64)

La Raspberry Pi 4 o 5 (8 GB o 4 GB) es ideal para actuar como servidor local autónomo en el mostrador del negocio.

### Opción A: Red Local (Wi-Fi / Ethernet en el local)
Si solo quieres acceder desde celulares, tablets y computadoras conectadas al módem del negocio:

1. Asigna una IP fija a tu Raspberry Pi en el módem (ej. `192.168.1.150`).
2. En la Raspberry Pi, edita `.env`:
   ```env
   DOMAIN=:80
   POSTGRES_PASSWORD=TuContrasenaSegura2026!
   ```
3. Arranca el sistema:
   ```bash
   docker compose -f docker-compose.raspberry.yml up -d --build
   ```
4. En cualquier celular o tablet conectado al Wi-Fi del negocio, abre en el navegador:
   `http://192.168.1.150`

---

### Opción B: Acceso Global con Cloudflare Tunnel (Sin abrir puertos en el módem)
Esta opción permite acceder a tu Raspberry Pi desde cualquier lugar del mundo con tu propio dominio y HTTPS seguro, sin tocar la configuración del módem y sin IP pública fija.

1. Ve a [Cloudflare Zero Trust](https://one.dash.cloudflare.com/) (Cuenta gratuita).
2. Ve a **Networks** > **Tunnels** > **Create a Tunnel**.
3. Selecciona **Cloudflared**, nómbralo (ej. `pos-raspberry`) y copia el **Tunnel Token**.
4. En la pestaña **Public Hostname**:
   - Subdomain: `pos`
   - Domain: `tudominio.com`
   - Service Type: `HTTP`
   - URL: `caddy:80`
5. En la Raspberry Pi, edita `.env`:
   ```env
   DOMAIN=:80
   POSTGRES_PASSWORD=TuContrasenaSegura2026!
   CLOUDFLARE_TUNNEL_TOKEN=eyJhIjoiYmNm...TuTokenDeCloudflare...
   ```
6. Inicia los servicios activando el perfil de túnel:
   ```bash
   docker compose -f docker-compose.raspberry.yml --profile tunnel up -d --build
   ```
7. En menos de 30 segundos, tu POS estará accesible mundialmente en `https://pos.tudominio.com` con HTTPS y protección DDoS de Cloudflare.

---

## Paso 5: Verificación del Sistema y Healthcheck

Puedes comprobar el estado de salud de todos los componentes ejecutando:

1. **Estado de contenedores:**
   ```bash
   docker compose ps
   ```
2. **Registro de logs en vivo:**
   ```bash
   docker compose logs -f backend
   docker compose logs -f caddy
   ```
3. **Healthcheck directo desde terminal:**
   ```bash
   curl -i http://localhost:8080/health
   ```
   Respuesta esperada:
   ```json
   {
     "status": "UP",
     "database": "POSTGRESQL",
     "products": 4512,
     "timestamp": "2026-11-25T17:15:00Z"
   }
   ```
4. **Prueba desde la Interfaz Gráfica:**
   En la pantalla de inicio de sesión (`LoginScreen`), haz clic en el enlace inferior **"Configurar URL del Servidor Backend"** y presiona **"Probar Conexión (/health)"**. Verás la confirmación verde y el motor de base de datos activo.

---

## Respaldos Automáticos de Base de Datos (PostgreSQL)

Para respaldar tu base de datos todos los días de forma automática:

1. Crea el script de respaldo en el servidor `/var/www/pos/backup_postgres.sh`:
   ```bash
   #!/bin/bash
   FECHA=$(date +"%Y-%m-%d_%H%M%S")
   DESTINO="/var/www/pos/backups"
   mkdir -p $DESTINO

   # Obtener contraseña desde .env
   export $(grep -v '^#' /var/www/pos/.env | xargs)

   # Ejecutar dump
   docker exec -t pos_postgres pg_dump -U pos_user pos_db | gzip > "$DESTINO/pos_backup_$FECHA.sql.gz"

   # Eliminar respaldos más antiguos a 30 días
   find $DESTINO -type f -name "*.sql.gz" -mtime +30 -delete

   echo "Respaldo completado: $DESTINO/pos_backup_$FECHA.sql.gz"
   ```
2. Dale permisos de ejecución:
   ```bash
   chmod +x /var/www/pos/backup_postgres.sh
   ```
3. Programa la tarea en `cron` para que se ejecute a las 2:00 AM:
   ```bash
   crontab -e
   # Agrega la línea:
   0 2 * * * /var/www/pos/backup_postgres.sh > /dev/null 2>&1
   ```

### Restauración de un Respaldo
Si alguna vez necesitas restaurar la base de datos:
```bash
gunzip < /var/www/pos/backups/pos_backup_ARCHIVO.sql.gz | docker exec -i pos_postgres psql -U pos_user -d pos_db
```

---

## Preguntas Frecuentes y Solución de Problemas

### 1. ¿Cómo instalo la PWA en celulares Android o iPhones?
- **Android (Chrome):** Entra a `https://pos.tudominio.com`, toca los tres puntos arriba a la derecha y elige **"Agregar a la pantalla principal"** o **"Instalar aplicación"**. Se abrirá en pantalla completa sin barra de navegación.
- **iPhone / iPad (Safari):** Entra a `https://pos.tudominio.com`, toca el botón de compartir (cuadrado con flecha hacia arriba) y selecciona **"Agregar al inicio"**.

### 2. ¿Qué pasa si se va el internet en el local?
El sistema sigue funcionando normalmente gracias a SQLite WebAssembly. Puedes buscar productos por código de barras, agregar al carrito, registrar cobros e imprimir tickets. Cuando vuelva la conexión, el servicio `SyncWorker` sincronizará automáticamente todas las ventas pendientes con PostgreSQL.

### 3. ¿Cómo actualizo el sistema cuando haga cambios en el código?
1. Compila la Web localmente con `scripts\build_web_release.bat`.
2. Sube la carpeta `build/web` al servidor.
3. Si cambiaste código de Go:
   ```bash
   docker compose -f docker-compose.prod.yml up -d --build backend
   ```
   Caddy y PostgreSQL no necesitan reiniciarse.
