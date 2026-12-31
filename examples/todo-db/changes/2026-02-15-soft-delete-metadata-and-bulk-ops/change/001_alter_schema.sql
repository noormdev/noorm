-- =============================================================================
-- 001 — Additive schema changes
-- =============================================================================
-- All statements are idempotent so re-running this change (or applying it on
-- top of an already-migrated database) is a no-op.
-- -----------------------------------------------------------------------------

-- Soft-delete column + partial index for fast "active" reads.
ALTER TABLE "user"
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMP WITH TIME ZONE NULL;

CREATE INDEX IF NOT EXISTS idx_user_active
    ON "user" (id)
    WHERE deleted_at IS NULL;


-- JSONB metadata on todo + GIN index for membership / path queries.
ALTER TABLE todo
    ADD COLUMN IF NOT EXISTS metadata JSONB NOT NULL DEFAULT '{}'::jsonb;

CREATE INDEX IF NOT EXISTS idx_todo_metadata
    ON todo USING GIN (metadata);
