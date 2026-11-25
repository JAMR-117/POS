package migrations

import (
	"context"
	"embed"
	"fmt"
	"log"
	"sort"

	"github.com/jackc/pgx/v5/pgxpool"
)

//go:embed *.up.sql
var MigrationFS embed.FS

// RunMigrations aplica secuencialmente todos los scripts .up.sql embebidos si no han sido ejecutados previamente
// y garantiza la creación de la tienda matriz SUC-001.
func RunMigrations(ctx context.Context, pool *pgxpool.Pool) error {
	if pool == nil {
		log.Println("[MIGRATIONS] PostgreSQL no está disponible. Omitiendo migraciones automáticas.")
		return nil
	}

	log.Println("[MIGRATIONS] Verificando y ejecutando migraciones automáticas en PostgreSQL...")

	// 1. Crear tabla de control de versiones de esquemas
	createSchemaTableSQL := `
	CREATE TABLE IF NOT EXISTS schema_migrations (
		version VARCHAR(255) PRIMARY KEY,
		applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
	);`
	if _, err := pool.Exec(ctx, createSchemaTableSQL); err != nil {
		return fmt.Errorf("error asegurando tabla schema_migrations: %w", err)
	}

	// 2. Leer archivos embebidos
	entries, err := MigrationFS.ReadDir(".")
	if err != nil {
		return fmt.Errorf("error leyendo scripts de migración embebidos: %w", err)
	}

	var filenames []string
	for _, entry := range entries {
		if !entry.IsDir() {
			filenames = append(filenames, entry.Name())
		}
	}
	sort.Strings(filenames)

	// 3. Aplicar cada migración pendiente en orden secuencial
	for _, filename := range filenames {
		var exists bool
		checkQuery := `SELECT EXISTS(SELECT 1 FROM schema_migrations WHERE version = $1);`
		if err := pool.QueryRow(ctx, checkQuery, filename).Scan(&exists); err != nil {
			return fmt.Errorf("error consultando estado de migración %s: %w", filename, err)
		}

		if exists {
			continue
		}

		content, err := MigrationFS.ReadFile(filename)
		if err != nil {
			return fmt.Errorf("error leyendo contenido de %s: %w", filename, err)
		}

		log.Printf("[MIGRATIONS] Aplicando migración: %s...", filename)
		tx, err := pool.Begin(ctx)
		if err != nil {
			return fmt.Errorf("error iniciando transacción para %s: %w", filename, err)
		}

		if _, err := tx.Exec(ctx, string(content)); err != nil {
			_ = tx.Rollback(ctx)
			return fmt.Errorf("error ejecutando migración %s: %w", filename, err)
		}

		recordSQL := `INSERT INTO schema_migrations (version, applied_at) VALUES ($1, NOW());`
		if _, err := tx.Exec(ctx, recordSQL, filename); err != nil {
			_ = tx.Rollback(ctx)
			return fmt.Errorf("error registrando migración %s en schema_migrations: %w", filename, err)
		}

		if err := tx.Commit(ctx); err != nil {
			return fmt.Errorf("error haciendo commit de migración %s: %w", filename, err)
		}

		log.Printf("[MIGRATIONS] ✅ Migración %s aplicada exitosamente.", filename)
	}

	// 4. Asegurar tienda matriz SUC-001 en PostgreSQL
	matrizTiendaID := "8377312b-9a2a-4d0f-b74d-f2e0ca6c4d2a"
	insertTiendaMatrizSQL := `
	INSERT INTO tiendas (id, clave, nombre, activo)
	VALUES ($1, 'SUC-001', 'Tienda Principal Matriz', true)
	ON CONFLICT (clave) DO NOTHING;`

	if _, err := pool.Exec(ctx, insertTiendaMatrizSQL, matrizTiendaID); err != nil {
		log.Printf("[MIGRATIONS] Advertencia al verificar tienda matriz SUC-001: %v", err)
	} else {
		log.Println("[MIGRATIONS] ✅ Tienda matriz SUC-001 verificada y activa.")
	}

	return nil
}
