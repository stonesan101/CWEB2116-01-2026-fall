
## Setup database

```bash
cd database/setup
mysql -u root -p < create-db-and-users.sql # database + app_owner + app_admin + app_api
mysql -u root -p < schemas.sql # tables
mysql -u root -p < privileges.sql # grants
```

### Verify privileges

```bash
mysql -u root -p < tests/check-privileges.sql # lists tables, PKs, FKs, app_api grants
mysql -u app_api -p --force < tests/test-modify-privileges.sql # every line SHOULD SAY "command denied"
```

### Example query

```bash
mysql -u app_admin -p < example-query.sql # Inserts and reads a test card. app_owner or app_admin.
```
