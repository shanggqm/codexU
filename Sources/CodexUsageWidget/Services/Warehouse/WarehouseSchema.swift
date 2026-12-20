import Foundation

enum WarehouseSchema {
    static let version: Int64 = 4
    static let antigravityParserRevision = "2"
    static let claudeParserRevision = "2"
    static let codexInferenceParserRevision = "3"
    static let maxPageCount: Int64 = 32_768       // 4 KiB * 32,768 = 128 MiB hard ceiling
    static let journalSizeLimit: Int64 = 33_554_432 // 32 MiB WAL cap
    static let cacheSizeKB: Int64 = -16_384       // 16 MiB SQLite page cache cap
    static let sigChunkCapacity = 256             // 256 * 16 bytes = 4 KiB per chunk

    static let ddl: String = """
    CREATE TABLE warehouse_meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
    );

    CREATE TABLE source_cursor (
        source_pk INTEGER PRIMARY KEY AUTOINCREMENT,
        runtime TEXT NOT NULL CHECK(runtime IN ('codex', 'claude-code', 'antigravity')),
        logical_id TEXT NOT NULL,
        parent_logical_id TEXT,
        file_format TEXT NOT NULL CHECK(file_format IN ('jsonl', 'zst', 'unknown')),
        stamp_json TEXT NOT NULL DEFAULT '{}',
        logical_offset INTEGER NOT NULL DEFAULT 0 CHECK(logical_offset >= 0),
        parser_state_json TEXT NOT NULL DEFAULT '{}',
        source_updated_ms INTEGER NOT NULL DEFAULT 0,
        created_at_ms INTEGER NOT NULL DEFAULT 0,
        source_kind TEXT NOT NULL DEFAULT 'main',
        project_key TEXT NOT NULL DEFAULT '',
        project_name TEXT NOT NULL DEFAULT '',
        automation_id TEXT,
        thread_model TEXT,
        saw_token_event INTEGER NOT NULL DEFAULT 0 CHECK(saw_token_event IN (0, 1)),
        raw_token_event_count INTEGER NOT NULL DEFAULT 0 CHECK(raw_token_event_count >= 0),
        raw_inference_event_count INTEGER NOT NULL DEFAULT 0 CHECK(raw_inference_event_count >= 0),
        fork_prefix_tokens INTEGER NOT NULL DEFAULT 0 CHECK(fork_prefix_tokens >= 0),
        fork_prefix_inferences INTEGER NOT NULL DEFAULT 0 CHECK(fork_prefix_inferences >= 0),
        token_prefix_locked INTEGER NOT NULL DEFAULT 0 CHECK(token_prefix_locked IN (0, 1)),
        inference_prefix_locked INTEGER NOT NULL DEFAULT 0 CHECK(inference_prefix_locked IN (0, 1)),
        sig_epoch INTEGER NOT NULL DEFAULT 0,
        status TEXT NOT NULL CHECK(status IN ('pending', 'complete', 'missing_preserved', 'corrupt_backoff')),
        needs_rebuild INTEGER NOT NULL DEFAULT 0 CHECK(needs_rebuild IN (0, 1)),
        fail_count INTEGER NOT NULL DEFAULT 0,
        retry_after_ms INTEGER NOT NULL DEFAULT 0,
        last_error_code TEXT,
        last_parsed_at_ms INTEGER NOT NULL DEFAULT 0,
        UNIQUE(runtime, logical_id)
    );

    CREATE INDEX idx_cursor_queue
        ON source_cursor(status, retry_after_ms, source_updated_ms DESC);
    CREATE INDEX idx_cursor_parent
        ON source_cursor(runtime, parent_logical_id)
        WHERE parent_logical_id IS NOT NULL;

    CREATE TABLE source_sig_chunk (
        source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
        kind TEXT NOT NULL CHECK(kind IN ('token', 'inference')),
        chunk_idx INTEGER NOT NULL CHECK(chunk_idx >= 0),
        item_count INTEGER NOT NULL CHECK(item_count BETWEEN 1 AND 256),
        hashes BLOB NOT NULL CHECK(length(hashes) = item_count * 16),
        PRIMARY KEY(source_pk, kind, chunk_idx)
    );

    CREATE TABLE claude_msg_ref (
        message_key TEXT NOT NULL,
        source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
        locator_rank TEXT NOT NULL,
        PRIMARY KEY(message_key, source_pk)
    );
    CREATE INDEX idx_claude_msg_ref_source ON claude_msg_ref(source_pk);

    CREATE TABLE dws_source_usage_15m (
        source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
        runtime TEXT NOT NULL CHECK(runtime IN ('codex', 'claude-code', 'antigravity')),
        utc_15m_bucket INTEGER NOT NULL,
        model TEXT NOT NULL,
        service_tier TEXT NOT NULL,
        is_long_context INTEGER NOT NULL CHECK(is_long_context IN (0, 1)),
        project_key TEXT NOT NULL,
        project_name TEXT NOT NULL,
        input_tokens INTEGER NOT NULL DEFAULT 0,
        cached_input_tokens INTEGER NOT NULL DEFAULT 0,
        cache_write_tokens INTEGER NOT NULL DEFAULT 0,
        output_tokens INTEGER NOT NULL DEFAULT 0,
        reasoning_output_tokens INTEGER NOT NULL DEFAULT 0,
        total_tokens INTEGER NOT NULL DEFAULT 0,
        billable_cached_tokens INTEGER NOT NULL DEFAULT 0,
        billable_cache_write_tokens INTEGER NOT NULL DEFAULT 0,
        billable_cache_write_1h_tokens INTEGER NOT NULL DEFAULT 0,
        event_count INTEGER NOT NULL DEFAULT 0,
        last_active_ms INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(source_pk, utc_15m_bucket, model, service_tier, is_long_context, project_key)
    );
    CREATE INDEX idx_dws_usage_runtime_bucket
        ON dws_source_usage_15m(runtime, utc_15m_bucket);

    CREATE TABLE dws_source_tool_skill (
        source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
        runtime TEXT NOT NULL CHECK(runtime IN ('codex', 'claude-code', 'antigravity')),
        item_kind TEXT NOT NULL CHECK(item_kind IN ('tool', 'skill')),
        item_key TEXT NOT NULL,
        display_name TEXT NOT NULL,
        source_label TEXT NOT NULL,
        skill_path TEXT,
        call_count INTEGER NOT NULL DEFAULT 0,
        last_seen_ms INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(source_pk, item_kind, item_key)
    );

    CREATE TABLE dwd_inference_sample_35d (
        source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
        seq INTEGER NOT NULL,
        completed_at_ms INTEGER NOT NULL,
        model TEXT NOT NULL,
        effort TEXT NOT NULL,
        duration_ms INTEGER NOT NULL CHECK(duration_ms >= 100),
        output_tokens INTEGER NOT NULL CHECK(output_tokens > 0),
        reasoning_tokens INTEGER NOT NULL DEFAULT 0,
        input_tokens INTEGER NOT NULL DEFAULT 0,
        cached_input_tokens INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(source_pk, seq)
    );
    CREATE INDEX idx_dwd_inf_time ON dwd_inference_sample_35d(completed_at_ms);

    CREATE TABLE dwd_leadership_interval_35d (
        source_pk INTEGER NOT NULL REFERENCES source_cursor(source_pk) ON DELETE CASCADE,
        interval_uid TEXT NOT NULL,
        runtime TEXT NOT NULL CHECK(runtime IN ('codex', 'claude-code', 'antigravity')),
        worker_id TEXT NOT NULL,
        worker_kind TEXT NOT NULL CHECK(worker_kind IN ('main', 'subagent', 'automation')),
        project_key TEXT NOT NULL,
        project_name TEXT NOT NULL,
        start_ms INTEGER NOT NULL,
        end_ms INTEGER NOT NULL CHECK(end_ms > start_ms),
        quality TEXT NOT NULL CHECK(quality IN ('fact', 'derived')),
        is_autonomous INTEGER NOT NULL CHECK(is_autonomous IN (0, 1)),
        PRIMARY KEY(source_pk, interval_uid)
    );
    CREATE INDEX idx_dwd_lead_end ON dwd_leadership_interval_35d(end_ms);
    """
}
