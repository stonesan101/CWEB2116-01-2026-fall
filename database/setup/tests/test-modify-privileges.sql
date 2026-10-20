-- Run as app_api. Every statement must fail with "command denied".
-- Use: mysql -u app_api -p --force < test-modify-privileges.sql
DROP TABLE app_db.scans;
UPDATE app_db.users SET role = 'admin';
INSERT INTO app_db.objects (label, display_name) VALUES ('test', 'Test');
UPDATE app_db.model_versions SET is_active = TRUE;
UPDATE app_db.predictions SET confidence = 1;
UPDATE app_db.scans SET user_id = 1;
UPDATE app_db.feedback SET review_status = 'approved';
SELECT * FROM mysql.user;
