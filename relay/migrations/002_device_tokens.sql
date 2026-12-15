-- 002_device_tokens.sql (plan/36-push-notifications, step 2)
-- Push device tokens, UPSERT keyed by (pair_id = owner/app pubkey, device_id = stable UUID).
CREATE TABLE IF NOT EXISTS device_tokens (
  pair_id    TEXT NOT NULL,
  device_id  TEXT NOT NULL,
  fcm_token  TEXT NOT NULL,
  platform   TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (pair_id, device_id)
);
CREATE INDEX IF NOT EXISTS idx_device_tokens_pair ON device_tokens(pair_id);
