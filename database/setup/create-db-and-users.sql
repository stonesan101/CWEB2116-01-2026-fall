CREATE DATABASE app_db CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;

-- MySQL prints each generated password once. Copy them straight into the local auth_server/.env (see .env.example at the repo root).
-- Run each line to make sure you get the right password
CREATE USER 'app_owner'@'%' IDENTIFIED BY RANDOM PASSWORD;
CREATE USER 'app_admin'@'%' IDENTIFIED BY RANDOM PASSWORD;
CREATE USER 'app_api'@'%' IDENTIFIED BY RANDOM PASSWORD;

-- app_owner only controls app_db.
-- app_admin and app_api get their narrow privileges after the tables are created.
GRANT ALL PRIVILEGES ON app_db.* TO 'app_owner'@'%' WITH GRANT OPTION;
