USE app_db;

-- People who use the app
CREATE TABLE users (
	id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
	email VARCHAR(255) NOT NULL,
	password_hash VARCHAR(255) NOT NULL,  -- hash the password!
	display_name VARCHAR(100) NULL,
	role ENUM('user', 'admin') NOT NULL DEFAULT 'user',
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
	PRIMARY KEY (id),
	UNIQUE KEY users_email_unique (email), -- case insensitive
	CONSTRAINT users_email_check CHECK (email LIKE '%_@_%')
) ENGINE=InnoDB;

-- Catalog of things the model can recognize
CREATE TABLE objects (
	id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
	label VARCHAR(100) NOT NULL, -- class name the model outputs
	display_name VARCHAR(100) NOT NULL, -- shown in the app
	category VARCHAR(100) NULL,
	description TEXT NULL,
	attributes JSON NOT NULL DEFAULT (JSON_OBJECT()), -- details
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	PRIMARY KEY (id),
	UNIQUE KEY objects_label_unique (label)
) ENGINE=InnoDB;

-- Model version
CREATE TABLE model_versions (
	id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
	name VARCHAR(100) NOT NULL,
	version VARCHAR(50)  NOT NULL,
	description TEXT NULL,
	artifact_path VARCHAR(500) NULL,
	accuracy DECIMAL(5,4) NULL, -- 'x.xxxx'
	metrics JSON NOT NULL DEFAULT (JSON_OBJECT()),
	confidence_threshold DECIMAL(5,4) NOT NULL DEFAULT 0.7000, -- 70%
	is_active BOOLEAN NOT NULL DEFAULT FALSE,
	active_flag TINYINT GENERATED ALWAYS AS (IF(is_active, 1, NULL)) STORED, -- 1 when active, NULL otherwise.
	released_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	PRIMARY KEY (id),
	UNIQUE KEY model_versions_name_version_unique (name, version),
	UNIQUE KEY model_versions_one_active (active_flag),
	CONSTRAINT model_versions_accuracy_check CHECK (accuracy BETWEEN 0 AND 1),
	CONSTRAINT model_versions_threshold_check CHECK (confidence_threshold BETWEEN 0 AND 1)
) ENGINE=InnoDB;

-- An image the user submitted
CREATE TABLE scans (
	id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
	user_id BIGINT UNSIGNED NOT NULL,
	image_path VARCHAR(500) NOT NULL, -- storage location
	image_mime_type ENUM('image/png', 'image/jpeg', 'image/webp') NOT NULL, -- valid image types
	image_size_bytes INT UNSIGNED NOT NULL,
	status ENUM('pending', 'completed', 'failed') NOT NULL DEFAULT 'pending',
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	PRIMARY KEY (id),
	KEY scans_user_id_created_at_idx (user_id, created_at),
	CONSTRAINT scans_user_fk FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE,
	CONSTRAINT scans_size_check CHECK (image_size_bytes > 0)
) ENGINE=InnoDB;

-- Model result
CREATE TABLE predictions (
	id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
	scan_id BIGINT UNSIGNED NOT NULL,
	object_id BIGINT UNSIGNED NOT NULL,
	model_version_id BIGINT UNSIGNED NOT NULL,
	confidence DECIMAL(5,4) NOT NULL,
	rank_position SMALLINT UNSIGNED NOT NULL DEFAULT 1, -- "rank" was reserved
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	PRIMARY KEY (id),
	UNIQUE KEY predictions_scan_model_rank_unique (scan_id, model_version_id, rank_position),
	KEY predictions_object_id_idx (object_id),
	KEY predictions_model_version_id_idx (model_version_id),
	CONSTRAINT predictions_scan_fk FOREIGN KEY (scan_id) REFERENCES scans (id) ON DELETE CASCADE,
	CONSTRAINT predictions_object_fk FOREIGN KEY (object_id) REFERENCES objects (id) ON DELETE RESTRICT,
	CONSTRAINT predictions_model_version_fk FOREIGN KEY (model_version_id) REFERENCES model_versions (id) ON DELETE RESTRICT,
	CONSTRAINT predictions_confidence_check CHECK (confidence BETWEEN 0 AND 1),
	CONSTRAINT predictions_rank_check CHECK (rank_position >= 1)
) ENGINE=InnoDB;

-- A user confirming or correcting a prediction
CREATE TABLE feedback (
	id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
	prediction_id BIGINT UNSIGNED NOT NULL,
	user_id BIGINT UNSIGNED NOT NULL,
	is_correct BOOLEAN NOT NULL,
	corrected_object_id BIGINT UNSIGNED NULL,
	comment VARCHAR(1000) NULL,
	review_status ENUM('pending', 'approved', 'rejected') NOT NULL DEFAULT 'pending',
	reviewed_by BIGINT UNSIGNED NULL,
	reviewed_at TIMESTAMP NULL,
	created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
	PRIMARY KEY (id),
	UNIQUE KEY feedback_one_per_user (prediction_id, user_id),
	KEY feedback_user_id_idx (user_id),
	KEY feedback_corrected_object_id_idx (corrected_object_id),
	KEY feedback_review_queue_idx (review_status, created_at),
	CONSTRAINT feedback_prediction_fk FOREIGN KEY (prediction_id) REFERENCES predictions (id) ON DELETE CASCADE,
	CONSTRAINT feedback_user_fk FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE,
	CONSTRAINT feedback_corrected_object_fk FOREIGN KEY (corrected_object_id) REFERENCES objects (id) ON DELETE RESTRICT,
	CONSTRAINT feedback_reviewed_by_fk FOREIGN KEY (reviewed_by) REFERENCES users (id) ON DELETE SET NULL,
	CONSTRAINT feedback_correction_only_if_wrong CHECK (is_correct = FALSE OR corrected_object_id IS NULL)
) ENGINE=InnoDB;

-- One row per scan
-- If a scan was predicted by more than one model version
-- only the newest top-ranked prediction is shown.
CREATE VIEW scan_history AS
SELECT
	s.id AS scan_id,
	s.user_id,
	s.image_path AS image_reference,
	o.display_name AS predicted_object,
	p.confidence,
	mv.version AS model_version,
	s.created_at AS scanned_at,
	f.is_correct AS feedback_is_correct,
	co.display_name AS feedback_corrected_object
FROM scans s
LEFT JOIN predictions p ON p.id = (
	SELECT MAX(p2.id) FROM predictions p2
	WHERE p2.scan_id = s.id AND p2.rank_position = 1
)
LEFT JOIN objects o ON o.id = p.object_id
LEFT JOIN model_versions mv ON mv.id = p.model_version_id
LEFT JOIN feedback f ON f.prediction_id = p.id AND f.user_id = s.user_id
LEFT JOIN objects co ON co.id = f.corrected_object_id;
