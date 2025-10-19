# Add Custom Restore Command Support

## Summary

This PR adds support for custom restore commands in pg_rman, addressing issue #156. Users can now specify custom commands to restore archived WAL files, enabling support for compressed archives (e.g., using gzip/gunzip) and other custom archive handling scenarios.

## Changes

### 1. New Configuration Option

Added a new `--restore-command` option that allows users to specify a custom command for restoring archived WAL files during recovery.

**Usage:**
```bash
pg_rman restore -B /path/to/backup --restore-command='gunzip -c /path/to/archive/%f > %p'
```

**Configuration File:**
The option can also be set in `pg_rman.ini`:
```ini
RESTORE_COMMAND=gunzip -c /path/to/archive/%f > %p
```

### 2. Implementation Details

#### Modified Files:
- **pg_rman.c**: Added `restore_command` configuration option and command-line parameter
- **pg_rman.h**: Updated `do_restore()` function signature to include `restore_command` parameter
- **restore.c**: 
  - Modified `do_restore()`, `configure_recovery_options()`, and `create_recovery_configuration_file()` to accept and use custom restore command
  - Updated logic to use custom command when provided, otherwise fall back to default `cp` command

#### Code Changes:
1. Added global variable `restore_command` in pg_rman.c
2. Added option entry for `--restore-command` in the options array
3. Updated help documentation to include the new option
4. Modified restore configuration file generation to use custom command when specified
5. Maintained backward compatibility - default behavior unchanged when option not specified

### 3. Test Coverage

Added comprehensive test cases in `sql/restore.sh`:
- **TEST-0021**: Verifies custom restore command is correctly set in `pg_rman_recovery.conf`
- **TEST-0022**: Verifies default restore command is used when custom command not specified

### 4. Backward Compatibility

This change is fully backward compatible:
- When `--restore-command` is not specified, pg_rman uses the default `cp` command as before
- Existing configurations and scripts will continue to work without modification
- Only users who need custom restore commands need to use the new option

## Use Cases

This feature enables several important use cases:

1. **Compressed Archives**: Use gzip/gunzip or other compression tools
   ```bash
   # Archive command in postgresql.conf
   archive_command = 'gzip -c %p > /path/to/archive/%f.gz'
   
   # Restore with pg_rman
   pg_rman restore --restore-command='gunzip -c /path/to/archive/%f.gz > %p'
   ```

2. **Custom Archive Storage**: Integrate with custom storage systems
   ```bash
   pg_rman restore --restore-command='custom-fetch-script %f %p'
   ```

3. **Network Storage**: Retrieve archives from remote locations
   ```bash
   pg_rman restore --restore-command='scp user@host:/archive/%f %p'
   ```

## Testing

### Manual Testing Steps:

1. **Setup test environment**:
   ```bash
   initdb -D /tmp/pgdata
   # Configure postgresql.conf with compressed archives
   echo "archive_command = 'gzip -c %p > /tmp/archive/%f.gz'" >> /tmp/pgdata/postgresql.conf
   ```

2. **Initialize pg_rman**:
   ```bash
   pg_rman init -B /tmp/backup
   ```

3. **Create a full backup**:
   ```bash
   pg_rman backup -B /tmp/backup -b full -D /tmp/pgdata
   pg_rman validate -B /tmp/backup
   ```

4. **Restore with custom command**:
   ```bash
   pg_ctl stop -D /tmp/pgdata
   pg_rman restore -B /tmp/backup --restore-command='gunzip -c /tmp/archive/%f.gz > %p'
   ```

5. **Verify recovery configuration**:
   ```bash
   cat /tmp/pgdata/pg_rman_recovery.conf
   # Should contain: restore_command = 'gunzip -c /tmp/archive/%f.gz > %p'
   ```

### Automated Tests:

Run the regression tests:
```bash
make installcheck
```

The new tests (TEST-0021 and TEST-0022) verify:
- Custom restore command is correctly written to pg_rman_recovery.conf
- Default restore command is used when custom command not provided

## Documentation

Updated help output to include the new option:
```
Restore options:
  --restore-command           custom restore command for archived WAL (e.g., 'gunzip -c %p > %f')
```

## Related Issues

Fixes #156

## Example Scenarios

### Scenario 1: Compressed WAL Archives with gzip

**Archive Setup**:
```sql
-- In postgresql.conf
archive_command = 'gzip -c %p > /mnt/archive/%f.gz'
```

**Restore**:
```bash
pg_rman restore -B /backup --restore-command='gunzip -c /mnt/archive/%f.gz > %p'
```

### Scenario 2: Using from pg_rman.ini

Create or edit `pg_rman.ini` in your backup directory:
```ini
BACKUP_PATH=/path/to/backup
ARCLOG_PATH=/path/to/archive
PGDATA=/path/to/pgdata
RESTORE_COMMAND=gunzip -c /path/to/archive/%f.gz > %p
```

Then simply run:
```bash
pg_rman restore
```

## Notes

- The `%f` placeholder in the restore command is replaced with the WAL file name by PostgreSQL
- The `%p` placeholder is replaced with the target path by PostgreSQL
- Single quotes in the command should be escaped properly in configuration files
- The restore command is written directly to `pg_rman_recovery.conf` without modification

## Migration Guide

No migration needed. This is a new optional feature that doesn't affect existing functionality.

For users who want to use compressed archives:

1. Update your archive_command to compress WAL files
2. Add `--restore-command` option when running pg_rman restore
3. Or add `RESTORE_COMMAND` to your pg_rman.ini file

## Checklist

- [x] Code changes implemented
- [x] Help documentation updated
- [x] Test cases added
- [x] Expected test output updated
- [x] Backward compatibility maintained
- [x] No breaking changes

## Additional Notes

This implementation follows the existing pattern in pg_rman for configuration options and maintains consistency with how PostgreSQL handles the restore_command parameter in recovery.conf/postgresql.conf.

