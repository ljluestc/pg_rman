# Testing Guide for Custom Restore Command Feature

This guide provides comprehensive steps to test the custom restore command feature implementation.

## Prerequisites

1. **PostgreSQL installed** (version 10 or higher recommended)
2. **Development tools**: gcc, make
3. **PostgreSQL development headers** (postgresql-devel or postgresql-server-dev package)

### Check Prerequisites

```bash
# Check PostgreSQL
pg_config --version

# Check if PostgreSQL is in PATH
which psql
which pg_ctl
which initdb

# Check gcc/make
gcc --version
make --version
```

## Step 1: Compile pg_rman

```bash
cd /home/calelin/dev/pg_rman

# Clean previous builds
make clean 2>/dev/null || true

# Compile
make

# Install (may require sudo)
sudo make install
# OR install to custom location
make install DESTDIR=/tmp/pg_rman_install
```

**Expected output**: No compilation errors, `pg_rman` binary created

## Step 2: Verify Basic Functionality

```bash
# Check pg_rman is working
./pg_rman --version
./pg_rman --help

# Verify --restore-command option appears in help
./pg_rman --help | grep -A 1 "restore-command"
```

**Expected output**: 
```
  --restore-command           custom restore command for archived WAL (e.g., 'gunzip -c %p > %f')
```

## Step 3: Run Automated Regression Tests

```bash
cd /home/calelin/dev/pg_rman

# Run all regression tests
make installcheck

# OR run only restore tests
make installcheck REGRESS=restore
```

**What to look for**:
- All tests should pass
- Check for TEST-0021 and TEST-0022 in the output
- No failures or unexpected differences

**Check test results**:
```bash
# View test results
cat regression.diffs  # Should be empty if all tests pass

# View detailed output
cat results/restore.out

# Compare with expected
diff expected/restore.out results/restore.out
```

## Step 4: Manual Test - Custom Restore Command

### 4.1 Setup Test Environment

```bash
# Create test directories
export TEST_BASE=/tmp/pg_rman_test
export PGDATA=$TEST_BASE/pgdata
export ARCLOG_PATH=$TEST_BASE/archive
export BACKUP_PATH=$TEST_BASE/backup

mkdir -p $PGDATA $ARCLOG_PATH $BACKUP_PATH

# Initialize PostgreSQL cluster
initdb -D $PGDATA --no-locale

# Configure PostgreSQL for archiving with gzip
cat >> $PGDATA/postgresql.conf <<EOF
port = 5555
wal_level = replica
archive_mode = on
archive_command = 'gzip -c %p > $ARCLOG_PATH/%f.gz'
max_wal_size = 512MB
EOF
```

### 4.2 Start PostgreSQL and Create Test Data

```bash
# Start PostgreSQL
pg_ctl -D $PGDATA -l $TEST_BASE/pg.log start

# Wait for startup
sleep 2

# Create test database and data
psql -p 5555 -d postgres <<EOF
CREATE DATABASE testdb;
\c testdb
CREATE TABLE test_data (id serial, data text, created timestamp default now());
INSERT INTO test_data (data) SELECT 'test_' || generate_series(1, 1000);
SELECT count(*) FROM test_data;
EOF
```

### 4.3 Initialize pg_rman and Create Backup

```bash
# Initialize pg_rman
./pg_rman init -B $BACKUP_PATH

# Configure pg_rman
cat > $BACKUP_PATH/pg_rman.ini <<EOF
BACKUP_PATH=$BACKUP_PATH
PGDATA=$PGDATA
ARCLOG_PATH=$ARCLOG_PATH
SRVLOG_PATH=$TEST_BASE/srvlog
EOF

# Create full backup
./pg_rman backup -B $BACKUP_PATH -b full -p 5555 -d postgres

# Validate backup
./pg_rman validate -B $BACKUP_PATH

# Check backup was created
./pg_rman show -B $BACKUP_PATH
```

### 4.4 Create More Data and Switch WAL

```bash
# Create more data
psql -p 5555 -d testdb <<EOF
INSERT INTO test_data (data) SELECT 'after_backup_' || generate_series(1, 500);
SELECT count(*) FROM test_data;
SELECT pg_switch_wal();
EOF

# Wait for archive
sleep 2

# Verify compressed WAL files exist
ls -lh $ARCLOG_PATH/*.gz
```

### 4.5 Test Custom Restore Command

```bash
# Save current data for comparison
psql -p 5555 -d testdb -t -c "SELECT count(*) FROM test_data" > $TEST_BASE/count_before.txt

# Stop PostgreSQL
pg_ctl -D $PGDATA stop -m fast

# Backup the data directory (safety)
cp -a $PGDATA $PGDATA.backup

# RESTORE WITH CUSTOM COMMAND - This is the key test!
./pg_rman restore -B $BACKUP_PATH \
  --restore-command="gunzip -c $ARCLOG_PATH/%f.gz > %p"

# Verify pg_rman_recovery.conf was created correctly
echo "=== Checking pg_rman_recovery.conf ==="
cat $PGDATA/pg_rman_recovery.conf

# Check for custom restore command
if grep -q "restore_command = 'gunzip -c $ARCLOG_PATH/%f.gz > %p'" $PGDATA/pg_rman_recovery.conf; then
    echo "✓ SUCCESS: Custom restore command correctly configured!"
else
    echo "✗ FAILED: Custom restore command not found in config"
    exit 1
fi

# Start PostgreSQL for recovery
pg_ctl -D $PGDATA -l $TEST_BASE/pg_recovery.log start

# Wait for recovery to complete
echo "Waiting for recovery to complete..."
for i in {1..30}; do
    if psql -p 5555 -d testdb -c "SELECT 1" &>/dev/null; then
        echo "✓ PostgreSQL is ready"
        break
    fi
    sleep 2
done

# Verify data was recovered
psql -p 5555 -d testdb -t -c "SELECT count(*) FROM test_data" > $TEST_BASE/count_after.txt

echo "=== Data Verification ==="
echo "Before: $(cat $TEST_BASE/count_before.txt)"
echo "After:  $(cat $TEST_BASE/count_after.txt)"

if diff $TEST_BASE/count_before.txt $TEST_BASE/count_after.txt; then
    echo "✓ SUCCESS: Data recovered correctly!"
else
    echo "⚠ WARNING: Data counts differ (may be expected if recovery target was specified)"
fi
```

### 4.6 Test Default Restore Command (Backward Compatibility)

```bash
# Stop PostgreSQL
pg_ctl -D $PGDATA stop -m fast

# Remove compressed archives and create uncompressed ones
rm -f $ARCLOG_PATH/*.gz
# (In real scenario, you'd need to recreate backups with uncompressed archives)

# Restore without custom command - should use default 'cp'
./pg_rman restore -B $BACKUP_PATH

# Verify default command is used
echo "=== Checking default restore command ==="
cat $PGDATA/pg_rman_recovery.conf

if grep -q "restore_command = 'cp $ARCLOG_PATH/%f %p'" $PGDATA/pg_rman_recovery.conf; then
    echo "✓ SUCCESS: Default restore command correctly configured!"
else
    echo "⚠ Note: Check restore_command in pg_rman_recovery.conf"
fi
```

### 4.7 Test with pg_rman.ini Configuration

```bash
# Stop PostgreSQL
pg_ctl -D $PGDATA stop -m fast

# Add RESTORE_COMMAND to pg_rman.ini
echo "RESTORE_COMMAND=gunzip -c $ARCLOG_PATH/%f.gz > %p" >> $BACKUP_PATH/pg_rman.ini

# Restore (should read restore_command from pg_rman.ini)
./pg_rman restore -B $BACKUP_PATH

# Verify custom command from config file was used
echo "=== Checking restore command from pg_rman.ini ==="
cat $PGDATA/pg_rman_recovery.conf

if grep -q "gunzip -c $ARCLOG_PATH/%f.gz > %p" $PGDATA/pg_rman_recovery.conf; then
    echo "✓ SUCCESS: Restore command from pg_rman.ini works!"
else
    echo "✗ FAILED: Restore command from pg_rman.ini not applied"
fi
```

## Step 5: Cleanup

```bash
# Stop PostgreSQL
pg_ctl -D $PGDATA stop -m immediate

# Remove test data
rm -rf $TEST_BASE

echo "✓ Cleanup complete"
```

## Expected Test Results Summary

| Test | Expected Result |
|------|----------------|
| Compilation | ✓ No errors, binary created |
| Help text | ✓ --restore-command option listed |
| Regression tests | ✓ All tests pass, including TEST-0021 and TEST-0022 |
| Custom command (CLI) | ✓ Custom command in pg_rman_recovery.conf |
| Custom command (recovery) | ✓ Recovery completes successfully |
| Default command | ✓ Default 'cp' command used when not specified |
| Config file | ✓ RESTORE_COMMAND from pg_rman.ini applied |

## Troubleshooting

### If compilation fails:

```bash
# Install PostgreSQL development packages
# Ubuntu/Debian:
sudo apt-get install postgresql-server-dev-all

# RHEL/CentOS:
sudo yum install postgresql-devel

# Set PG_CONFIG if needed
export PG_CONFIG=/usr/pgsql-XX/bin/pg_config
make clean && make
```

### If tests fail:

```bash
# Check detailed test output
cat regression.diffs
cat regression.out

# Run individual test manually
bash sql/restore.sh
```

### If restore fails:

```bash
# Check PostgreSQL logs
cat $TEST_BASE/pg_recovery.log

# Check pg_rman logs
./pg_rman show -B $BACKUP_PATH

# Verify WAL files exist
ls -l $ARCLOG_PATH/
```

## Quick Validation Checklist

Run this quick script to validate the implementation:

```bash
#!/bin/bash
echo "=== pg_rman Custom Restore Command Validation ==="

# 1. Check binary exists
if [ -x ./pg_rman ]; then
    echo "✓ pg_rman binary found"
else
    echo "✗ pg_rman binary not found - run 'make' first"
    exit 1
fi

# 2. Check help includes new option
if ./pg_rman --help 2>&1 | grep -q "restore-command"; then
    echo "✓ --restore-command option in help text"
else
    echo "✗ --restore-command option missing from help"
    exit 1
fi

# 3. Check source files have changes
if grep -q "restore_command" pg_rman.c && \
   grep -q "restore_command" restore.c && \
   grep -q "restore_command" pg_rman.h; then
    echo "✓ Source code changes present"
else
    echo "✗ Source code changes incomplete"
    exit 1
fi

# 4. Check test files
if grep -q "TEST-0021" sql/restore.sh && \
   grep -q "TEST-0022" sql/restore.sh && \
   grep -q "custom restore command" sql/restore.sh; then
    echo "✓ Test cases added"
else
    echo "✗ Test cases incomplete"
    exit 1
fi

# 5. Check expected output
if grep -q "TEST-0021" expected/restore.out && \
   grep -q "TEST-0022" expected/restore.out; then
    echo "✓ Expected test output updated"
else
    echo "✗ Expected test output not updated"
    exit 1
fi

echo ""
echo "=== All validation checks passed! ==="
echo "Ready for testing with PostgreSQL"
```

Save this as `validate.sh` and run:
```bash
chmod +x validate.sh
./validate.sh
```

## Final Verification

Before submitting the PR, ensure:

- [ ] Code compiles without warnings
- [ ] All regression tests pass
- [ ] Manual test with compressed archives works
- [ ] Default behavior (without --restore-command) still works
- [ ] Configuration file (pg_rman.ini) support works
- [ ] Help text is clear and accurate
- [ ] No memory leaks (run with valgrind if possible)
- [ ] Code follows existing pg_rman style conventions

## Performance Testing (Optional but Recommended)

```bash
# Test with large number of WAL files
# Compare restore time with and without compression
time ./pg_rman restore -B $BACKUP_PATH --restore-command="gunzip -c $ARCLOG_PATH/%f.gz > %p"
time ./pg_rman restore -B $BACKUP_PATH  # default cp command
```

Good luck with testing! 🚀


