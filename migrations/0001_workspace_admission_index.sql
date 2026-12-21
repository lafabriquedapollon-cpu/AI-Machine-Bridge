-- Supports the atomic outstanding-job count used by Workspace admission.
CREATE INDEX IF NOT EXISTS idx_workspace_admission_status_expiry
ON workspace_jobs(status, expires_at);
