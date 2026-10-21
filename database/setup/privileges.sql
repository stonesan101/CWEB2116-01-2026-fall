-- RUN AFTER SCHEMAS.SQL!!!
-- MySQL refuses table grants on tables that don't exist yet.

-- Admins, can insert and update cards and model versions
GRANT SELECT, INSERT, UPDATE ON app_db.objects TO 'app_admin'@'%';
GRANT SELECT, INSERT, UPDATE ON app_db.model_versions TO 'app_admin'@'%';
GRANT SELECT, UPDATE (review_status, reviewed_by, reviewed_at) ON app_db.feedback TO 'app_admin'@'%';
GRANT SELECT ON app_db.scan_history TO 'app_admin'@'%';

GRANT SELECT ON app_db.objects TO 'app_api'@'%';
GRANT SELECT ON app_db.model_versions TO 'app_api'@'%';

-- Users, no UPDATE on role so the API can never make someone an admin
GRANT SELECT, INSERT, DELETE ON app_db.users TO 'app_api'@'%';
GRANT UPDATE (email, password_hash, display_name) ON app_db.users TO 'app_api'@'%';

-- Scans, status changes after upload, so a scan can't be moved to another user
GRANT SELECT, INSERT, DELETE ON app_db.scans TO 'app_api'@'%';
GRANT UPDATE (status) ON app_db.scans TO 'app_api'@'%';

-- Predictions, should never be edited
GRANT SELECT, INSERT ON app_db.predictions TO 'app_api'@'%';

-- Feedback, users can edit their feedback, but not the review columns.
GRANT SELECT, INSERT, DELETE ON app_db.feedback TO 'app_api'@'%';
GRANT UPDATE (is_correct, corrected_object_id, comment) ON app_db.feedback TO 'app_api'@'%';

GRANT SELECT ON app_db.scan_history TO 'app_api'@'%';
