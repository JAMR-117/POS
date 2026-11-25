# ==============================================================================
# Multi-stage Dockerfile para POS Backend Go
# Compatible con arquitecturas multi-plataforma: linux/amd64 (VPS) y linux/arm64 (Raspberry Pi 4/5)
# ==============================================================================

# STAGE 1: Compilador estático
FROM --platform=$BUILDPLATFORM golang:1.23-alpine AS builder

# Instalar herramientas básicas de compilación y certificados raíz
RUN apk add --no-cache git ca-certificates tzdata

WORKDIR /src

# Cachear capas de dependencias Go
COPY go.mod go.sum ./
RUN go mod download

# Copiar el código fuente completo (incluyendo migraciones SQL embebidas)
COPY . .

# Argumentos provistos automáticamente por Docker Buildx para multi-arquitectura
ARG TARGETOS
ARG TARGETARCH

# Compilar binario estático optimizado (sin dependencias CGO)
RUN CGO_ENABLED=0 GOOS=${TARGETOS:-linux} GOARCH=${TARGETARCH:-amd64} \
    go build -trimpath -ldflags="-s -w" -o /app/pos_backend ./cmd/api

# STAGE 2: Imagen de ejecución mínima y segura (Alpine Linux)
FROM alpine:3.20

# Certificados SSL para sincronización HTTPS y zona horaria
RUN apk add --no-cache ca-certificates tzdata wget \
    && addgroup -g 10001 -S appgroup \
    && adduser -u 10001 -S appuser -G appgroup

WORKDIR /app

# Crear directorio de datos para almacenamiento JSON local/fallback
RUN mkdir -p /app/data && chown -R appuser:appgroup /app

# Copiar el binario estático desde el builder
COPY --from=builder --chown=appuser:appgroup /app/pos_backend /app/pos_backend

# Ejecutar con usuario sin privilegios por seguridad
USER appuser

# Exponer el puerto del API REST
EXPOSE 8080

# Healthcheck interno del contenedor
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD wget --no-verbose --tries=1 --spider http://127.0.0.1:8080/health || exit 1

# Comando de arranque del servidor
ENTRYPOINT ["/app/pos_backend"]
