# Implementation Guide: Custom Archive and Restore Commands

## Quick Reference

**Files to Modify:**
1. `pg_rman.h` - Add extern declarations
2. `pg_rman.c` - Add global variables and options array entries
3. `restore.c` - Update functions to use custom command

**Estimated Effort**: 2-3 hours for core implementation + testing

## Step-by-Step Implementation

### Step 1: Add Global Variable Declarations (pg_rman.h)

**File**: `/home/calelin/dev/pg_rman/pg_rman.h`
**Location**: After existing extern declarations (around lines 146-223)

```c
/* Existing externs */
extern char *backup_path;
extern char *pgdata;
extern char *arclog_path;

/* ADD THESE LINES */
extern char *restore_command_param;
extern char *archive_command_param;  /* For documentation/future use */
```

### Step 2: Define Global Variables (pg_rman.c)

**File**: `/home/calelin/dev/pg_rman/pg_rman.c`
**Location**: After existing global variables (around lines 22-53)

```c
/* Existing variables */
char *backup_path = NULL;
char *pgdata = NULL;
char *arclog_path = NULL;

/* ADD THESE LINES */
char *restore_command_param = NULL;
char *archive_command_param = NULL;
```

### Step 3: Add Configuration Options (pg_rman.c)

**File**: `/home/calelin/dev/pg_rman/pg_rman.c`
**Location**: In the `options[]` array (lines 64-103)

**Before the `{ 0 }` terminator, add:**

```c
static pgut_option options[] =
{
    /* ... existing options ... */
    { 's', 'A', "arclog-path", &arclog_path, SOURCE_ENV },
    { 's', 'B', "backup-path", &backup_path, SOURCE_ENV },

    /* ADD THESE LINES */
    { 's', 200, "restore-command", &restore_command_param, SOURCE_FILE_STRICT },
    { 's', 201, "archive-command", &archive_command_param, SOURCE_FILE_STRICT },

    { 0 }  /* Keep this terminator */
};
```

**Notes:**
- `'s'` = string type
- `200, 201` = option codes for long-only options (no short form like -r)
- `SOURCE_FILE_STRICT` = allow config file + command-line, but not environment variables

### Step 4: Update Function Signatures (restore.c)

**File**: `/home/calelin/dev/pg_rman/restore.c`

#### 4a. Update configure_recovery_options()

Find the function declaration (around line 757):

```c
/* BEFORE */
static void
configure_recovery_options(const char *target_time,
                          const char *target_xid,
                          const char *target_inclusive,
                          TimeLineID target_tli)

/* AFTER */
static void
configure_recovery_options(const char *target_time,
                          const char *target_xid,
                          const char *target_inclusive,
                          TimeLineID target_tli,
                          const char *restore_command)
```

#### 4b. Update create_recovery_configuration_file()

Find the function declaration (around line 867):

```c
/* BEFORE */
static void
create_recovery_configuration_file(const char *target_time,
                                   const char *target_xid,
                                   const char *target_inclusive,
                                   TimeLineID target_tli)

/* AFTER */
static void
create_recovery_configuration_file(const char *target_time,
                                   const char *target_xid,
                                   const char *target_inclusive,
                                   TimeLineID target_tli,
                                   const char *restore_command)
```

### Step 5: Update Function Calls (restore.c)

#### 5a. Update call in do_restore()

Find where `configure_recovery_options()` is called (around line 700-800):

```c
/* BEFORE */
configure_recovery_options(target_time,
                          target_xid,
                          target_inclusive,
                          target_tli);

/* AFTER */
configure_recovery_options(target_time,
                          target_xid,
                          target_inclusive,
                          target_tli,
                          restore_command_param);
```

#### 5b. Update call in configure_recovery_options()

Find where `create_recovery_configuration_file()` is called (inside `configure_recovery_options()`):

```c
/* BEFORE */
create_recovery_configuration_file(target_time,
                                   target_xid,
                                   target_inclusive,
                                   target_tli);

/* AFTER */
create_recovery_configuration_file(target_time,
                                   target_xid,
                                   target_inclusive,
                                   target_tli,
                                   restore_command);
```

### Step 6: Implement Custom Command Logic (restore.c)

**File**: `/home/calelin/dev/pg_rman/restore.c`
**Location**: Line 894 in `create_recovery_configuration_file()`

**BEFORE:**
```c
fprintf(fp, "restore_command = 'cp %s/%%f %%p'\n", arclog_path);
```

**AFTER:**
```c
/*
 * Write restore_command to recovery configuration.
 * If user specified a custom restore_command, use it with %s substitution
 * for arclog_path. Otherwise, use the default 'cp' command.
 */
if (restore_command && restore_command[0] != '\0')
{
    char expanded_command[2048];

    /* Substitute %s with arclog_path in the custom command */
    snprintf(expanded_command, sizeof(expanded_command),
             restore_command, arclog_path);

    fprintf(fp, "restore_command = '%s'\n", expanded_command);

    elog(INFO, "Using custom restore_command: %s", expanded_command);
}
else
{
    /* Default behavior - use standard cp command */
    fprintf(fp, "restore_command = 'cp %s/%%f %%p'\n", arclog_path);

    elog(DEBUG, "Using default restore_command");
}
```

### Step 7: Add Validation (Optional but Recommended)

Add validation function in `restore.c` before `create_recovery_configuration_file()`:

```c
/*
 * Validate custom restore command
 * Checks for reasonable length and presence of required placeholders
 */
static void
validate_restore_command(const char *command)
{
    size_t len;

    if (!command || command[0] == '\0')
        return;  /* NULL or empty is valid (use default) */

    len = strlen(command);

    /* Check maximum length */
    if (len > 2048)
        ereport(ERROR,
                (errcode(ERROR_ARGS),
                 errmsg("RESTORE_COMMAND too long: %zu characters (max 2048)", len)));

    /* Warn if %s placeholder is missing (for arclog_path substitution) */
    if (strstr(command, "%s") == NULL)
        ereport(WARNING,
                (errcode(ERROR_ARGS),
                 errmsg("RESTORE_COMMAND does not contain %%s placeholder for archive path"),
                 errhint("The command should include %%s which will be replaced with the archive directory path")));

    /* Warn if %%f or %%p placeholders are missing */
    if (strstr(command, "%f") == NULL)
        ereport(WARNING,
                (errcode(ERROR_ARGS),
                 errmsg("RESTORE_COMMAND does not contain %%%%f placeholder for WAL filename"),
                 errhint("PostgreSQL's restore_command typically includes %%%%f for the file name")));

    if (strstr(command, "%p") == NULL)
        ereport(WARNING,
                (errcode(ERROR_ARGS),
                 errmsg("RESTORE_COMMAND does not contain %%%%p placeholder for target path"),
                 errhint("PostgreSQL's restore_command typically includes %%%%p for the target path")));
}
```

Call this validation function in `create_recovery_configuration_file()` before using the command:

```c
/* In create_recovery_configuration_file(), before fprintf */
validate_restore_command(restore_command);

if (restore_command && restore_command[0] != '\0')
{
    /* ... rest of the code ... */
}
```

## Configuration Examples

### Example 1: pg_rman.ini Configuration

Create or edit `<backup_path>/pg_rman.ini`:

```ini
# Standard options
BACKUP_MODE=FULL
BACKUP_PATH=/backup/pg_rman
KEEP_DATA_GENERATIONS=3

# Custom restore command for gzip-compressed archives
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'

# Archive command (for user reference - not used by pg_rman)
# This should match your PostgreSQL archive_command
ARCHIVE_COMMAND='gzip -c < %p > /backup/archive/%f'
```

### Example 2: Command-line Usage

```bash
# Restore with custom command from command line
pg_rman restore \
    --backup-path=/backup/pg_rman \
    --restore-command='gzip -dc %s/%%f > %%p'

# Restore with default command (no custom command specified)
pg_rman restore --backup-path=/backup/pg_rman
```

## Testing Procedure

### Test 1: Default Behavior (No Custom Command)

```bash
# 1. Create a backup
pg_rman backup --backup-mode=full

# 2. Restore without custom command
pg_rman restore

# 3. Verify pg_rman_recovery.conf contains default command
cat $PGDATA/pg_rman_recovery.conf | grep restore_command
# Expected: restore_command = 'cp /backup/archive/%f %p'
```

### Test 2: Config File Custom Command

```bash
# 1. Add to pg_rman.ini
echo "RESTORE_COMMAND='gzip -dc %s/%%f > %%p'" >> /backup/pg_rman.ini

# 2. Create compressed WAL files for testing
gzip /backup/archive/000000010000000000000001

# 3. Restore
pg_rman restore

# 4. Verify pg_rman_recovery.conf contains custom command
cat $PGDATA/pg_rman_recovery.conf | grep restore_command
# Expected: restore_command = 'gzip -dc /backup/archive/%f > %p'

# 5. Start PostgreSQL and verify recovery works
pg_ctl start
```

### Test 3: Command-line Override

```bash
# 1. Config file has one command
echo "RESTORE_COMMAND='zstd -dc %s/%%f > %%p'" > /backup/pg_rman.ini

# 2. Override with different command via command line
pg_rman restore --restore-command='gzip -dc %s/%%f > %%p'

# 3. Verify command-line version is used
cat $PGDATA/pg_rman_recovery.conf | grep restore_command
# Expected: restore_command = 'gzip -dc /backup/archive/%f > %p' (gzip, not zstd)
```

### Test 4: Validation Errors

```bash
# Test command that's too long
pg_rman restore --restore-command='<very long command over 2048 chars>'
# Expected: ERROR: RESTORE_COMMAND too long

# Test empty command
pg_rman restore --restore-command=''
# Expected: Uses default cp command (no error)
```

### Test 5: Integration Test with Real PostgreSQL

```bash
#!/bin/bash
# Full integration test

# 1. Setup PostgreSQL with archiving enabled
cat >> $PGDATA/postgresql.conf <<EOF
archive_mode = on
archive_command = 'gzip -c < %p > /backup/archive/%f.gz'
EOF

# 2. Start PostgreSQL and generate some WAL
pg_ctl start
psql -c "CREATE TABLE test (id int); INSERT INTO test SELECT generate_series(1, 10000);"
psql -c "SELECT pg_switch_wal();"

# 3. Create pg_rman backup
pg_rman backup --backup-mode=full
pg_rman validate

# 4. Simulate disaster - stop and delete data directory
pg_ctl stop
rm -rf $PGDATA/*

# 5. Restore with custom command
echo "RESTORE_COMMAND='gzip -dc %s/%%f > %%p'" > /backup/pg_rman.ini
pg_rman restore

# 6. Start PostgreSQL and verify recovery
pg_ctl start
psql -c "SELECT count(*) FROM test;"
# Expected: 10000 rows
```

## Troubleshooting

### Issue 1: "restore_command failed"

**Symptoms**: PostgreSQL logs show restore_command failures during recovery

**Possible Causes**:
1. Custom command syntax error
2. Missing dependencies (gzip not installed)
3. File permissions
4. Incorrect placeholders

**Debug Steps**:
```bash
# 1. Check pg_rman_recovery.conf
cat $PGDATA/pg_rman_recovery.conf | grep restore_command

# 2. Test command manually
WAL_FILE="000000010000000000000001"
TARGET="/tmp/test_restore"
gzip -dc /backup/archive/$WAL_FILE > $TARGET

# 3. Check PostgreSQL logs
tail -f $PGDATA/log/postgresql-*.log
```

### Issue 2: Placeholder Not Substituted

**Symptoms**: Command contains literal %s instead of path

**Cause**: Missing %s in custom command

**Solution**:
```ini
# WRONG
RESTORE_COMMAND='gzip -dc /backup/archive/%%f > %%p'

# CORRECT
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'
```

### Issue 3: Shell Escaping Issues

**Symptoms**: Command with special characters fails

**Solution**: Use proper quoting in pg_rman.ini
```ini
# For complex commands with quotes/pipes
RESTORE_COMMAND='sh -c "gzip -dc %s/%%f | dd of=%%p bs=1M"'
```

## Code Review Checklist

- [ ] Global variables declared in pg_rman.h
- [ ] Global variables defined in pg_rman.c
- [ ] Options added to options[] array with correct type and flags
- [ ] Function signatures updated with new parameter
- [ ] Function calls pass the parameter through
- [ ] Command substitution logic implemented correctly
- [ ] Default behavior preserved when custom command is NULL/empty
- [ ] Validation function added and called
- [ ] Error messages are clear and helpful
- [ ] Code follows existing pg_rman style
- [ ] Comments explain the logic
- [ ] No memory leaks (using stack allocation)
- [ ] Buffer overflow protection (snprintf with size)

## Performance Considerations

- **Configuration parsing**: Add < 1ms (one additional string option)
- **Memory usage**: 2 pointers (16 bytes) + command string (typically < 100 bytes)
- **Runtime impact**: One additional if-statement during restore configuration generation
- **No impact on**: Backup performance, restore performance, catalog size

## Security Considerations

### Shell Injection Risk

**Risk**: Custom commands are executed by PostgreSQL's shell

**Example Vulnerable Configuration**:
```ini
# DANGEROUS if WAL_FILE is user-controlled
RESTORE_COMMAND='cat %s/$(malicious_command) > %%p'
```

**Mitigation**:
1. **Document the risk** in README and release notes
2. **Recommend safe practices**:
   - Only use trusted commands
   - Avoid complex shell constructs
   - Test commands thoroughly before production use
3. **Note**: This is the same risk as PostgreSQL's native restore_command

**Safe Examples**:
```ini
# Safe: Simple command with standard tools
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'

# Safe: Cloud storage with trusted tools
RESTORE_COMMAND='aws s3 cp s3://bucket/%%f - | gzip -dc > %%p'

# Potentially unsafe: Complex shell logic
RESTORE_COMMAND='bash -c "if [ -f %s/%%f ]; then cat %s/%%f > %%p; fi"'
```

## Documentation Updates Required

### 1. README.md Updates

#### Section: Configuration Parameters

Add to the configuration parameters table:

| Parameter         | Type   | Description | Default |
|-------------------|--------|-------------|---------|
| RESTORE_COMMAND   | string | Custom command for WAL restoration. Use %s for archive path, %%f for filename, %%p for target path. | cp %s/%%f %%p |
| ARCHIVE_COMMAND   | string | Reference for PostgreSQL archive_command (not used by pg_rman). | (none) |

#### Section: Command-line Options (pg_rman restore)

Add to restore options:

```
--restore-command=COMMAND
    Specify custom restore command for WAL files. Overrides RESTORE_COMMAND
    in pg_rman.ini. Command should include %s (archive path), %%f (filename),
    and %%p (target path) placeholders.
```

#### Section: Examples

Add new section:

```markdown
### Using Compressed WAL Archives

If you compress WAL files during archiving, configure pg_rman to use a custom
restore command:

**1. Configure PostgreSQL to compress during archiving:**

```ini
# postgresql.conf
archive_mode = on
archive_command = 'gzip -c < %p > /backup/archive/%f.gz'
```

**2. Configure pg_rman to decompress during restore:**

```ini
# pg_rman.ini
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'
```

**3. Perform backup and restore as normal:**

```bash
pg_rman backup --backup-mode=full
pg_rman validate
pg_rman restore  # Will use custom restore_command
```

**Other compression formats:**

- **zstd**: `RESTORE_COMMAND='zstd -dc %s/%%f > %%p'`
- **bzip2**: `RESTORE_COMMAND='bzip2 -dc %s/%%f > %%p'`
- **lz4**: `RESTORE_COMMAND='lz4 -dc %s/%%f > %%p'`
```

### 2. Add CONFIGURATION.md (New File)

Create comprehensive configuration guide with:
- All parameters explained
- Precedence rules
- Advanced examples (cloud storage, encryption, etc.)
- Troubleshooting section

### 3. Release Notes

```markdown
## pg_rman 1.3.19

### New Features

#### Custom Archive and Restore Commands (#156)

Users can now specify custom restore commands for WAL file restoration, enabling:
- **Compressed archives**: Use gzip, zstd, bzip2, etc.
- **Cloud storage**: Integrate with S3, GCS, Azure Blob
- **Custom pipelines**: Encryption, validation, logging

**Configuration Example:**
```ini
# pg_rman.ini
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'
```

**Command-line Example:**
```bash
pg_rman restore --restore-command='gzip -dc %s/%%f > %%p'
```

**Backward Compatibility:**
- Fully backward compatible
- Default behavior unchanged if RESTORE_COMMAND not specified
- No migration required for existing backups

**Security Note:**
- Custom commands are executed by shell - use trusted commands only
- Same security considerations as PostgreSQL's restore_command

See README.md for detailed examples and usage.
```

## Git Commit Strategy

### Commit 1: Core Implementation
```bash
git add pg_rman.h pg_rman.c restore.c
git commit -m "Add support for custom restore commands

- Add RESTORE_COMMAND and ARCHIVE_COMMAND configuration options
- Update restore.c to use custom restore_command when specified
- Maintain backward compatibility with default cp command
- Add validation for command length and placeholder presence

Implements #156"
```

### Commit 2: Documentation
```bash
git add README.md CONFIGURATION.md PRD_CUSTOM_ARCHIVE_RESTORE_COMMANDS.md
git commit -m "Document custom restore command feature

- Update README with RESTORE_COMMAND parameter
- Add examples for gzip, zstd, cloud storage
- Add troubleshooting section
- Include security considerations

Related to #156"
```

### Commit 3: Tests
```bash
git add t/test_custom_restore.sh
git commit -m "Add tests for custom restore commands

- Test default behavior preservation
- Test config file and command-line options
- Test gzip compression workflow
- Test validation errors

Related to #156"
```

## Timeline

- **Day 1**: Implement core changes (Steps 1-6) - 3 hours
- **Day 2**: Add validation (Step 7), testing - 4 hours
- **Day 3**: Documentation updates - 3 hours
- **Day 4**: Code review, final testing - 2 hours
- **Day 5**: PR submission and review feedback

**Total Effort**: ~12-15 hours

## Success Criteria

✅ Custom restore command works with gzip/gunzip
✅ Configuration file option (RESTORE_COMMAND) works
✅ Command-line option (--restore-command) works
✅ Command-line overrides configuration file
✅ Default behavior preserved when option not specified
✅ Validation provides clear error messages
✅ Integration test with PostgreSQL succeeds
✅ All existing regression tests pass
✅ Documentation updated
✅ Code review approved

## Next Steps After Implementation

1. **Create GitHub Issue** with implementation details
2. **Submit Pull Request** with all commits
3. **Beta Testing** with community users
4. **Address Review Feedback**
5. **Merge to Master**
6. **Release Version 1.3.19**
7. **Announce Feature** in release notes and community channels
