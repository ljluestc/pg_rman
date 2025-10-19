# Product Requirements Document: Custom Archive and Restore Commands

## Document Information
- **Feature**: Custom Archive and Restore Commands
- **Issue**: #156
- **Status**: Draft
- **Created**: 2025-10-18
- **Target Version**: 1.3.19

## Executive Summary

This PRD outlines the implementation of custom archive and restore commands for pg_rman, allowing users to specify custom commands (e.g., gzip/gunzip) for WAL archiving and restoration instead of the hard-coded `cp` command.

## Problem Statement

### Current Limitations
1. **Hard-coded restore command**: The restore_command in pg_rman_recovery.conf is hard-coded as `cp %s/%%f %%p` (restore.c:894)
2. **No compression support**: Users who compress WAL files during archiving cannot restore them without manual intervention
3. **Manual post-restore configuration**: Users must manually edit pg_rman_recovery.conf after restore but before starting PostgreSQL
4. **Inflexible workflow**: Cannot accommodate custom archiving strategies (encryption, remote storage, etc.)

### User Impact
- **Use Case 1**: User archives WAL files with gzip but cannot restore automatically
- **Use Case 2**: User needs custom commands for cloud storage (S3, GCS, etc.)
- **Use Case 3**: User has encrypted archives requiring custom decryption commands
- **Use Case 4**: User needs custom error handling or logging in archive/restore operations

### Business Justification
- **Operational efficiency**: Eliminates manual configuration steps
- **Flexibility**: Supports diverse backup strategies
- **Compatibility**: Aligns with PostgreSQL's native archive_command/restore_command flexibility
- **User satisfaction**: Addresses long-standing feature request (#156 since 2021)

## Goals and Success Metrics

### Primary Goals
1. Allow users to specify custom restore_command via configuration file
2. Allow users to specify custom restore_command via command-line option
3. Maintain backward compatibility with existing configurations
4. Follow pg_rman's existing configuration precedence model

### Secondary Goals
1. Support archive_command customization (for documentation/future use)
2. Provide clear validation and error messages
3. Support common use cases with examples

### Success Metrics
- Users can restore gzip-compressed WAL archives without manual intervention
- Configuration follows existing pg_rman patterns (no learning curve)
- Zero breaking changes to existing backups or configurations
- Feature adopted in production environments within 6 months

### Non-Goals (Out of Scope)
- Built-in compression/decompression (users provide their own commands)
- Command validation or safety checks beyond basic syntax
- Automatic detection of archive format
- Migration of existing archives

## User Stories

### User Story 1: Gzip Compression
**As a** database administrator
**I want to** use gzip to compress WAL archives
**So that** I can reduce storage costs and bandwidth usage

**Acceptance Criteria:**
- Can set `RESTORE_COMMAND='gzip -dc %s/%%f > %%p'` in pg_rman.ini
- pg_rman restore generates correct pg_rman_recovery.conf
- PostgreSQL successfully restores from compressed archives
- Error messages are clear if command fails

### User Story 2: Command-line Override
**As a** database administrator
**I want to** override restore_command from command line
**So that** I can test different restore strategies without editing config files

**Acceptance Criteria:**
- Can use `pg_rman restore --restore-command='gunzip -c %s/%%f > %%p'`
- Command-line option takes precedence over config file
- Help text documents the new option
- Validation ensures command contains required placeholders

### User Story 3: Cloud Storage
**As a** cloud infrastructure engineer
**I want to** use custom commands for S3/GCS
**So that** I can restore directly from cloud storage

**Acceptance Criteria:**
- Can set complex commands with pipes and arguments
- Commands with spaces and special characters work correctly
- Environment variables in commands are preserved
- Documentation includes cloud storage examples

### User Story 4: Backward Compatibility
**As a** existing pg_rman user
**I want** existing backups to continue working
**So that** I don't need to reconfigure or migrate

**Acceptance Criteria:**
- If no custom command specified, default `cp` behavior is used
- Existing pg_rman.ini files work without changes
- No changes required to existing backup procedures
- Release notes clearly state backward compatibility

## Functional Requirements

### FR1: Configuration File Support
**Priority**: P0 (Must Have)
**Description**: Support RESTORE_COMMAND in pg_rman.ini

**Details:**
- Add RESTORE_COMMAND option to configuration parser
- Format: `RESTORE_COMMAND='command with %s and %%f %%p'`
- Support both quoted and unquoted values
- Parse using existing pgut_readopt() mechanism
- Load during catalog_init_config() or config file parsing

**Example:**
```ini
BACKUP_MODE=FULL
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'
ARCHIVE_COMMAND='gzip -c < %p > /path/to/archive/%f'
```

### FR2: Command-line Option Support
**Priority**: P0 (Must Have)
**Description**: Support --restore-command command-line option

**Details:**
- Add --restore-command option to pg_rman restore
- Takes precedence over configuration file (SOURCE_CMDLINE)
- Follow existing getopt pattern in pg_rman.c
- Include in --help output

**Example:**
```bash
pg_rman restore --restore-command='gunzip -c %s/%%f > %%p'
```

### FR3: Placeholder Substitution
**Priority**: P0 (Must Have)
**Description**: Support PostgreSQL placeholders in custom commands

**Details:**
- `%s`: arclog_path (pg_rman's archive directory)
- `%%f`: WAL filename (double %% for shell escaping)
- `%%p`: Target path (double %% for shell escaping)
- Substitution happens in create_recovery_configuration_file()

**Current code (restore.c:894):**
```c
fprintf(fp, "restore_command = 'cp %s/%%f %%p'\n", arclog_path);
```

**New code:**
```c
if (restore_command_param && restore_command_param[0] != '\0')
    fprintf(fp, "restore_command = '%s'\n", restore_command_param);
else
    fprintf(fp, "restore_command = 'cp %s/%%f %%p'\n", arclog_path);
```

### FR4: Default Behavior Preservation
**Priority**: P0 (Must Have)
**Description**: Maintain existing default behavior

**Details:**
- If RESTORE_COMMAND not specified, use `cp %s/%%f %%p`
- No changes to existing backup/restore logic
- NULL or empty string treated as "use default"
- Zero impact on users who don't use the feature

### FR5: Archive Command Support (Documentation)
**Priority**: P1 (Should Have)
**Description**: Document ARCHIVE_COMMAND for user reference

**Details:**
- ARCHIVE_COMMAND is not directly used by pg_rman restore
- Document for user's PostgreSQL configuration
- Explain relationship between archive and restore commands
- Provide matching examples (gzip/gunzip, etc.)

**Note:** pg_rman backup does not control archive_command (PostgreSQL does), but documenting both helps users understand the complete workflow.

### FR6: Validation and Error Handling
**Priority**: P1 (Should Have)
**Description**: Basic validation of custom commands

**Details:**
- Warn if command doesn't contain `%s` or `%%f` or `%%p` (optional check)
- Provide clear error messages if restore fails
- Log the actual command being executed for debugging
- Validate command string length (reasonable limit)

### FR7: Configuration Precedence
**Priority**: P0 (Must Have)
**Description**: Follow pg_rman's configuration precedence model

**Precedence (low to high):**
1. Default value (NULL → use `cp` command)
2. Environment variable (if SOURCE_ENV supported)
3. Configuration file pg_rman.ini (SOURCE_FILE)
4. Command-line argument (SOURCE_CMDLINE)

## Technical Design

### Architecture Overview

```
┌─────────────────────────────────────────────────────────────┐
│                    Configuration Sources                     │
├───────────────┬──────────────────┬─────────────────────────┤
│  pg_rman.ini  │  Command Line    │  Default (NULL)         │
│  RESTORE_CMD  │  --restore-cmd   │  → cp %s/%%f %%p        │
└───────┬───────┴────────┬─────────┴──────────┬──────────────┘
        │                │                    │
        └────────────────┼────────────────────┘
                         │
                    ┌────▼─────┐
                    │  pgut_   │
                    │  getopt  │
                    │  readopt │
                    └────┬─────┘
                         │
                ┌────────▼──────────┐
                │ restore_command   │
                │ (global variable) │
                └────────┬──────────┘
                         │
                ┌────────▼───────────┐
                │  do_restore()      │
                │  restore.c:67      │
                └────────┬───────────┘
                         │
          ┌──────────────▼───────────────────┐
          │ configure_recovery_options()     │
          │ restore.c:757                    │
          └──────────────┬───────────────────┘
                         │
       ┌─────────────────▼────────────────────────┐
       │ create_recovery_configuration_file()     │
       │ restore.c:867                            │
       └─────────────────┬────────────────────────┘
                         │
          ┌──────────────▼────────────────┐
          │  Write restore_command to     │
          │  pg_rman_recovery.conf        │
          │  Custom OR default (cp)       │
          └───────────────────────────────┘
```

### File Changes Required

#### 1. pg_rman.h (Configuration Structure)
**Location**: Lines 146-223
**Change**: Add new configuration variable

```c
/* Existing globals */
extern char *backup_path;
extern char *pgdata;
extern char *arclog_path;

/* NEW: Add custom command globals */
extern char *restore_command_param;
extern char *archive_command_param;  /* For documentation */
```

#### 2. pg_rman.c (Global Variables)
**Location**: Lines 22-53
**Change**: Define the variables

```c
/* Existing variables */
char *backup_path = NULL;
char *pgdata = NULL;
char *arclog_path = NULL;

/* NEW: Custom command variables */
char *restore_command_param = NULL;
char *archive_command_param = NULL;
```

#### 3. pg_rman.c (Options Array)
**Location**: Lines 64-103
**Change**: Add to options[] array

```c
static pgut_option options[] =
{
    /* Existing options */
    { 's', 'D', "pgdata", &pgdata, SOURCE_ENV },
    { 's', 'A', "arclog-path", &arclog_path, SOURCE_ENV },
    { 's', 'B', "backup-path", &backup_path, SOURCE_ENV },

    /* NEW: Add custom command options */
    { 's', 200, "restore-command", &restore_command_param, SOURCE_FILE_STRICT },
    { 's', 201, "archive-command", &archive_command_param, SOURCE_FILE_STRICT },

    /* End marker */
    { 0 }
};
```

**Note**: Use numeric codes (200, 201) for long-only options without short codes. Use SOURCE_FILE_STRICT to allow config file and command-line but not environment variables.

#### 4. restore.c (Pass to Functions)
**Location**: Multiple functions
**Change**: Pass restore_command_param through call chain

```c
/* Function signatures to update */
static void configure_recovery_options(
    const char *target_time,
    const char *target_xid,
    const char *target_inclusive,
    TimeLineID target_tli,
    const char *restore_command);  /* ADD THIS */

static void create_recovery_configuration_file(
    const char *target_time,
    const char *target_xid,
    const char *target_inclusive,
    TimeLineID target_tli,
    const char *restore_command);  /* ADD THIS */
```

#### 5. restore.c (Command Generation)
**Location**: Line 894 in create_recovery_configuration_file()
**Change**: Use custom or default command

```c
/* BEFORE */
fprintf(fp, "restore_command = 'cp %s/%%f %%p'\n", arclog_path);

/* AFTER */
if (restore_command && restore_command[0] != '\0')
{
    /* User provided custom command - use %s for arclog_path substitution */
    char expanded_command[2048];
    snprintf(expanded_command, sizeof(expanded_command), restore_command, arclog_path);
    fprintf(fp, "restore_command = '%s'\n", expanded_command);
}
else
{
    /* Default behavior - use cp command */
    fprintf(fp, "restore_command = 'cp %s/%%f %%p'\n", arclog_path);
}
```

**Alternative (if user provides full path in command):**
```c
if (restore_command && restore_command[0] != '\0')
{
    /* User provided custom command - use as-is */
    fprintf(fp, "restore_command = '%s'\n", restore_command);
}
else
{
    /* Default behavior */
    fprintf(fp, "restore_command = 'cp %s/%%f %%p'\n", arclog_path);
}
```

#### 6. restore.c (Function Calls Update)
**Location**: Line 757+ (configure_recovery_options)
**Change**: Pass parameter through

```c
/* In do_restore() - around line 700 */
configure_recovery_options(
    target_time,
    target_xid,
    target_inclusive,
    target_tli,
    restore_command_param);  /* ADD THIS */

/* In configure_recovery_options() */
create_recovery_configuration_file(
    target_time,
    target_xid,
    target_inclusive,
    target_tli,
    restore_command);  /* ADD THIS */
```

### Data Structures

**Global Variables (pg_rman.c):**
```c
char *restore_command_param = NULL;  /* User-specified restore command */
char *archive_command_param = NULL;  /* For documentation only */
```

**Configuration Option Entry:**
```c
{
    's',                           /* Type: string */
    200,                          /* Option code (long-only) */
    "restore-command",            /* Long option name */
    &restore_command_param,       /* Target variable */
    SOURCE_FILE_STRICT           /* Allow file + cmdline, not env */
}
```

### Configuration Format

**pg_rman.ini Example:**
```ini
# Standard options
BACKUP_MODE=FULL
KEEP_DATA_GENERATIONS=3

# Custom restore command (NEW)
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'

# Archive command (for user reference/documentation)
# This is NOT used by pg_rman but should match PostgreSQL's archive_command
ARCHIVE_COMMAND='gzip -c < %p > /backup/archive/%f'
```

**Command-line Example:**
```bash
# Override with command-line option
pg_rman restore \
    --backup-path=/backup \
    --restore-command='gzip -dc %s/%%f > %%p'
```

### Placeholder Handling

**Format Options:**

**Option A: User provides %s for arclog_path**
```ini
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'
```
Code substitutes %s with arclog_path:
```c
snprintf(expanded, sizeof(expanded), restore_command, arclog_path);
fprintf(fp, "restore_command = '%s'\n", expanded);
```
Result: `restore_command = 'gzip -dc /backup/archive/%f > %p'`

**Option B: User provides full command (RECOMMENDED)**
```ini
RESTORE_COMMAND='gzip -dc /backup/archive/%%f > %%p'
```
Code uses as-is (no substitution):
```c
fprintf(fp, "restore_command = '%s'\n", restore_command);
```
Result: `restore_command = 'gzip -dc /backup/archive/%f > %p'`

**Recommendation**: Use Option A for consistency with existing arclog_path handling.

### Error Handling

**Validation Points:**
1. **Configuration parsing**: pgut_readopt() handles parse errors
2. **Command length**: Check < 2048 chars (or reasonable limit)
3. **Empty string**: Treat as NULL (use default)
4. **Invalid placeholders**: Optional warning if %s/%%f/%%p missing
5. **Restore failures**: PostgreSQL logs errors during recovery

**Example Validation:**
```c
if (restore_command_param)
{
    size_t len = strlen(restore_command_param);
    if (len == 0)
    {
        restore_command_param = NULL;  /* Treat empty as default */
    }
    else if (len > 2048)
    {
        ereport(ERROR,
            (errcode(ERROR_ARGS),
             errmsg("restore_command too long (%zu > 2048)", len)));
    }
    /* Optional: warn if placeholders missing */
    else if (strstr(restore_command_param, "%f") == NULL ||
             strstr(restore_command_param, "%p") == NULL)
    {
        ereport(WARNING,
            (errcode(ERROR_ARGS),
             errmsg("restore_command may be missing %%f or %%p placeholders")));
    }
}
```

## Non-Functional Requirements

### Performance
- **NFR1**: Configuration parsing adds < 1ms to startup time
- **NFR2**: String operations use stack allocation (no malloc for short commands)
- **NFR3**: No impact on backup performance (only affects restore configuration)

### Security
- **NFR4**: Document shell injection risks in user-provided commands
- **NFR5**: No automatic sanitization (users responsible for safe commands)
- **NFR6**: Recommend quoting and escaping best practices in documentation

### Reliability
- **NFR7**: Invalid configuration causes restore to fail-fast with clear error
- **NFR8**: Fallback to default `cp` if custom command is NULL or empty
- **NFR9**: No partial state - either use custom command or default

### Maintainability
- **NFR10**: Follow existing pg_rman code style and patterns
- **NFR11**: Use existing pgut_readopt() infrastructure
- **NFR12**: Add comments explaining placeholder substitution

### Compatibility
- **NFR13**: Backward compatible with all existing pg_rman configurations
- **NFR14**: Works with PostgreSQL 9.5+ (pg_rman's supported versions)
- **NFR15**: No changes to backup format or catalog structure

## Testing Requirements

### Unit Tests
1. **Test: Default behavior preserved**
   - Setup: No RESTORE_COMMAND in config
   - Execute: pg_rman restore
   - Verify: pg_rman_recovery.conf contains `cp %s/%%f %%p`

2. **Test: Config file custom command**
   - Setup: `RESTORE_COMMAND='gunzip -c %s/%%f > %%p'` in pg_rman.ini
   - Execute: pg_rman restore
   - Verify: pg_rman_recovery.conf contains gunzip command

3. **Test: Command-line override**
   - Setup: Different command in pg_rman.ini
   - Execute: pg_rman restore --restore-command='custom'
   - Verify: Command-line version is used

4. **Test: Empty string treated as default**
   - Setup: `RESTORE_COMMAND=''` in pg_rman.ini
   - Execute: pg_rman restore
   - Verify: Default `cp` command used

5. **Test: Placeholder substitution**
   - Setup: `RESTORE_COMMAND='cmd %s/%%f %%p'`, arclog_path='/archive'
   - Execute: pg_rman restore
   - Verify: Output contains `cmd /archive/%f %p`

### Integration Tests
1. **Test: Gzip restore workflow**
   - Setup: Create backup, gzip WAL files
   - Configure: `RESTORE_COMMAND='gzip -dc %s/%%f > %%p'`
   - Execute: pg_rman restore && pg_ctl start
   - Verify: PostgreSQL starts and recovers successfully

2. **Test: Complex command with pipes**
   - Setup: Command with multiple pipes and arguments
   - Execute: pg_rman restore
   - Verify: Command written correctly (shell escaping)

3. **Test: Long command**
   - Setup: Command with many arguments (< 2048 chars)
   - Execute: pg_rman restore
   - Verify: Command handled correctly

4. **Test: Invalid command fails gracefully**
   - Setup: `RESTORE_COMMAND='nonexistent_command %s/%%f %%p'`
   - Execute: pg_rman restore && pg_ctl start
   - Verify: PostgreSQL logs clear error about restore_command failure

### Regression Tests
1. **Test: Existing backups still work**
   - Setup: Backup created with old pg_rman version
   - Execute: Restore with new pg_rman (no custom command)
   - Verify: Restore succeeds with default behavior

2. **Test: Old config files still work**
   - Setup: pg_rman.ini without RESTORE_COMMAND
   - Execute: pg_rman restore
   - Verify: No errors, default behavior used

### Manual Test Cases
1. **Test: Help text displays new option**
   - Execute: `pg_rman restore --help`
   - Verify: --restore-command option documented

2. **Test: Error message on oversized command**
   - Setup: Command > 2048 chars
   - Execute: pg_rman restore
   - Verify: Clear error message about length

## Documentation Requirements

### User Documentation (README.md)
1. **Section: Configuration File Options**
   - Add RESTORE_COMMAND to options table
   - Describe format and placeholders
   - Provide gzip/gunzip example

2. **Section: Command-line Options**
   - Add --restore-command to restore command options
   - Explain precedence over config file

3. **Section: Examples**
   - **Example 1**: Gzip compression
   - **Example 2**: Remote storage (S3/GCS)
   - **Example 3**: Custom logging/error handling

### Developer Documentation
1. **Code comments in restore.c**
   - Explain placeholder substitution logic
   - Document default fallback behavior

2. **Configuration precedence**
   - Update any architecture docs with new option

### Release Notes
```markdown
## Version 1.3.19

### New Features
- **Custom Archive and Restore Commands (#156)**: Users can now specify custom
  restore_command in pg_rman.ini or via --restore-command option. This enables:
  - Compressed WAL archives (gzip, zstd, etc.)
  - Cloud storage integration (S3, GCS, etc.)
  - Custom encryption/decryption pipelines
  - Flexible restore strategies

### Configuration Example
```ini
# pg_rman.ini
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'
```

### Backward Compatibility
- Fully backward compatible with existing configurations
- If RESTORE_COMMAND not specified, default `cp` behavior is preserved
- No changes required to existing backup procedures
```

## Implementation Plan

### Phase 1: Core Implementation (Week 1)
1. Add global variables (pg_rman.h, pg_rman.c)
2. Add options array entries (pg_rman.c)
3. Update restore.c function signatures
4. Implement command substitution in restore.c:894
5. Basic validation (length, empty string)

### Phase 2: Testing (Week 2)
1. Write unit tests
2. Write integration tests
3. Test gzip/gunzip workflow
4. Test command-line override
5. Regression testing

### Phase 3: Documentation (Week 3)
1. Update README.md
2. Add code comments
3. Write examples
4. Prepare release notes

### Phase 4: Review and Release (Week 4)
1. Code review
2. Security review (shell injection risks)
3. Final testing
4. Release as version 1.3.19

## Risks and Mitigations

### Risk 1: Shell Injection
**Impact**: High
**Probability**: Medium
**Mitigation**:
- Document safe command practices
- Recommend avoiding user input in commands
- Note that PostgreSQL's restore_command has same risk
- Provide safe examples in documentation

### Risk 2: Breaking Changes
**Impact**: High
**Probability**: Low
**Mitigation**:
- Extensive regression testing
- Maintain default behavior when option not used
- Beta testing period before release

### Risk 3: Placeholder Confusion
**Impact**: Medium
**Probability**: Medium
**Mitigation**:
- Clear documentation with examples
- Optional validation warning if placeholders missing
- Provide troubleshooting guide

### Risk 4: Complex Commands Fail
**Impact**: Medium
**Probability**: Medium
**Mitigation**:
- Test various command formats
- Document limitations
- Provide PostgreSQL recovery.conf syntax reference
- Recommend testing commands manually first

## Open Questions

1. **Q: Should we validate placeholder syntax?**
   - A: Optional warning only - don't block (user may have valid reason)

2. **Q: Should archive_command be functional or documentation-only?**
   - A: Documentation-only (pg_rman doesn't control PostgreSQL's archiving)

3. **Q: Maximum command length?**
   - A: 2048 chars (reasonable for most use cases, same as some PostgreSQL limits)

4. **Q: Should we support %r (recovery.signal) placeholder?**
   - A: Not in v1 - can add later if requested

5. **Q: Environment variable support?**
   - A: No (SOURCE_FILE_STRICT) - config file and cmdline only for security

## Appendix A: Configuration Examples

### Example 1: Gzip Compression
```ini
# pg_rman.ini
RESTORE_COMMAND='gzip -dc %s/%%f > %%p'
```

### Example 2: Zstandard Compression
```ini
# pg_rman.ini
RESTORE_COMMAND='zstd -dc %s/%%f > %%p'
```

### Example 3: S3 with AWS CLI
```ini
# pg_rman.ini
RESTORE_COMMAND='aws s3 cp s3://bucket/archive/%%f - | gzip -dc > %%p'
```

### Example 4: GCS with gsutil
```ini
# pg_rman.ini
RESTORE_COMMAND='gsutil cat gs://bucket/archive/%%f | gunzip -c > %%p'
```

### Example 5: Custom Logging
```ini
# pg_rman.ini
RESTORE_COMMAND='(gzip -dc %s/%%f > %%p && echo "Restored %%f" >> /var/log/restore.log)'
```

### Example 6: SSH Remote Archive
```ini
# pg_rman.ini
RESTORE_COMMAND='ssh backup-server "cat /archive/%%f" | gzip -dc > %%p'
```

## Appendix B: PostgreSQL Recovery Configuration

### PostgreSQL 12+ (recovery.signal)
pg_rman generates postgresql.auto.conf with restore_command:
```conf
# postgresql.auto.conf (or pg_rman_recovery.conf included from it)
restore_command = 'gzip -dc /backup/archive/%f > %p'
```

### PostgreSQL 9.5-11 (recovery.conf)
pg_rman generates recovery.conf:
```conf
# recovery.conf
restore_command = 'gzip -dc /backup/archive/%f > %p'
```

### Placeholder Reference
- `%f`: WAL filename (e.g., 000000010000000000000001)
- `%p`: Target path where PostgreSQL expects the file
- `%r`: Recovery target (for restore points) - not used in v1

## Appendix C: Code References

### Key Files and Line Numbers
- **restore_command generation**: restore.c:894
- **Options array**: pg_rman.c:64-103
- **Global variables**: pg_rman.c:22-53
- **Config parsing**: pgut/pgut.c:679 (pgut_readopt)
- **Restore entry point**: restore.c:67 (do_restore)
- **Recovery config creation**: restore.c:867 (create_recovery_configuration_file)

### Related Functions
```c
do_restore()                              // restore.c:67
  └─ configure_recovery_options()         // restore.c:757
      └─ create_recovery_configuration_file()  // restore.c:867
          └─ fprintf(restore_command)     // restore.c:894 [MODIFY HERE]
```

## Approval and Sign-off

- [ ] Product Owner
- [ ] Engineering Lead
- [ ] Security Review
- [ ] Documentation Team
- [ ] QA Team

## Revision History

| Version | Date       | Author | Changes |
|---------|------------|--------|---------|
| 1.0     | 2025-10-18 | Claude | Initial PRD |
