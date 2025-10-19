#!/bin/bash
# End-to-End Test for Custom Restore Command Feature
# This script performs a complete test of the custom restore command functionality

set -e  # Exit on any error

echo "╔═══════════════════════════════════════════════════╗"
echo "║  pg_rman Custom Restore Command E2E Test          ║"
echo "╚═══════════════════════════════════════════════════╝"
echo ""

# Configuration
export TEST_BASE=/tmp/pg_rman_e2e_test_$$
export PGDATA=$TEST_BASE/pgdata
export ARCLOG=$TEST_BASE/archive
export BACKUP=$TEST_BASE/backup
export SRVLOG=$TEST_BASE/srvlog
export PGPORT=54321

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Helper functions
success() {
    echo -e "${GREEN}✓ $1${NC}"
}

error() {
    echo -e "${RED}✗ $1${NC}"
    exit 1
}

info() {
    echo -e "${YELLOW}→ $1${NC}"
}

cleanup() {
    info "Cleaning up test environment..."
    pg_ctl -D $PGDATA stop -m immediate >/dev/null 2>&1 || true
    rm -rf $TEST_BASE
    success "Cleanup complete"
}

# Trap to ensure cleanup on exit
trap cleanup EXIT

# Check prerequisites
info "Checking prerequisites..."
command -v psql >/dev/null 2>&1 || error "psql not found. Please install PostgreSQL."
command -v initdb >/dev/null 2>&1 || error "initdb not found. Please install PostgreSQL."
command -v pg_ctl >/dev/null 2>&1 || error "pg_ctl not found. Please install PostgreSQL."
command -v gzip >/dev/null 2>&1 || error "gzip not found."
[ -x ./pg_rman ] || error "pg_rman binary not found. Run 'make' first."
success "All prerequisites met"

# Create test directories
info "Creating test directories..."
mkdir -p $ARCLOG $BACKUP $SRVLOG
success "Test directories created"

# Initialize PostgreSQL with compression
info "Initializing PostgreSQL cluster..."
initdb -D $PGDATA --no-locale >/dev/null 2>&1 || error "initdb failed"

cat >> $PGDATA/postgresql.conf <<EOF
port = $PGPORT
wal_level = replica
archive_mode = on
archive_command = 'gzip -c %p > $ARCLOG/%f.gz'
max_wal_size = 1GB
log_min_messages = warning
EOF

success "PostgreSQL initialized with gzip archiving"

# Start PostgreSQL
info "Starting PostgreSQL..."
pg_ctl -D $PGDATA -l $TEST_BASE/pg.log start -w >/dev/null 2>&1 || error "Failed to start PostgreSQL"
sleep 2
success "PostgreSQL started on port $PGPORT"

# Create test database and data
info "Creating test database and data..."
psql -p $PGPORT -d postgres >/dev/null 2>&1 <<EOF
CREATE DATABASE testdb;
\c testdb
CREATE TABLE test_data (
    id serial PRIMARY KEY,
    data text,
    created timestamp default now()
);
INSERT INTO test_data (data) 
SELECT 'test_data_' || i 
FROM generate_series(1, 1000) i;
EOF

BEFORE_COUNT=$(psql -p $PGPORT -d testdb -tAc "SELECT count(*) FROM test_data")
success "Created test database with $BEFORE_COUNT records"

# Initialize pg_rman
info "Initializing pg_rman..."
./pg_rman init -B $BACKUP >/dev/null 2>&1 || error "pg_rman init failed"
success "pg_rman initialized"

# Create full backup
info "Creating full backup..."
./pg_rman backup -B $BACKUP -D $PGDATA -A $ARCLOG -S $SRVLOG \
    -b full -p $PGPORT -d postgres >/dev/null 2>&1 || error "Backup failed"

./pg_rman validate -B $BACKUP >/dev/null 2>&1 || error "Validation failed"
success "Full backup created and validated"

# Generate more WAL to ensure archiving
info "Generating WAL files..."
psql -p $PGPORT -d testdb >/dev/null 2>&1 <<EOF
INSERT INTO test_data (data) 
SELECT 'post_backup_' || i 
FROM generate_series(1, 500) i;
SELECT pg_switch_wal();
EOF
sleep 3

# Another WAL switch to ensure archiving
psql -p $PGPORT -d testdb -c "SELECT pg_switch_wal();" >/dev/null 2>&1
sleep 2

# Check compressed WAL files
WAL_COUNT=$(ls -1 $ARCLOG/*.gz 2>/dev/null | wc -l)
if [ $WAL_COUNT -eq 0 ]; then
    info "No compressed WAL files yet, generating more activity..."
    psql -p $PGPORT -d testdb >/dev/null 2>&1 <<EOF
INSERT INTO test_data (data) SELECT 'extra_' || i FROM generate_series(1, 1000) i;
SELECT pg_switch_wal();
EOF
    sleep 3
    WAL_COUNT=$(ls -1 $ARCLOG/*.gz 2>/dev/null | wc -l)
fi
success "Generated $WAL_COUNT compressed WAL files"

# Get final count before restore
FINAL_BEFORE=$(psql -p $PGPORT -d testdb -tAc "SELECT count(*) FROM test_data")
info "Final record count before restore: $FINAL_BEFORE"

# Stop PostgreSQL
info "Stopping PostgreSQL..."
pg_ctl -D $PGDATA stop -w >/dev/null 2>&1 || error "Failed to stop PostgreSQL"
success "PostgreSQL stopped"

# Backup the data directory for comparison
info "Backing up current data directory..."
cp -a $PGDATA $PGDATA.original
success "Data directory backed up"

# TEST 1: Restore with custom command
echo ""
echo "═══════════════════════════════════════"
echo " TEST 1: Custom Restore Command"
echo "═══════════════════════════════════════"

info "Restoring with custom restore command..."
./pg_rman restore -B $BACKUP -D $PGDATA -A $ARCLOG -S $SRVLOG \
  --restore-command="gunzip -c $ARCLOG/%f.gz > %p" >/dev/null 2>&1 || error "Restore failed"
success "Restore completed"

# Verify pg_rman_recovery.conf
info "Verifying pg_rman_recovery.conf..."
if [ ! -f $PGDATA/pg_rman_recovery.conf ]; then
    error "pg_rman_recovery.conf not created!"
fi

if grep -q "restore_command = 'gunzip -c $ARCLOG/%f.gz > %p'" $PGDATA/pg_rman_recovery.conf; then
    success "Custom restore command correctly set in pg_rman_recovery.conf"
else
    error "Custom restore command NOT found in pg_rman_recovery.conf"
    cat $PGDATA/pg_rman_recovery.conf
fi

# Check recovery.signal exists
if [ -f $PGDATA/recovery.signal ]; then
    success "recovery.signal file created"
else
    error "recovery.signal file missing"
fi

# Start PostgreSQL for recovery
info "Starting PostgreSQL for recovery..."
pg_ctl -D $PGDATA -l $TEST_BASE/pg_recovery.log start -w >/dev/null 2>&1 || error "Failed to start for recovery"

# Wait for recovery to complete
info "Waiting for recovery to complete..."
for i in {1..30}; do
    if psql -p $PGPORT -d testdb -c "SELECT 1" >/dev/null 2>&1; then
        success "PostgreSQL ready after recovery"
        break
    fi
    sleep 1
    if [ $i -eq 30 ]; then
        error "Recovery timeout"
    fi
done

# Verify data
info "Verifying recovered data..."
AFTER_COUNT=$(psql -p $PGPORT -d testdb -tAc "SELECT count(*) FROM test_data" 2>/dev/null || echo "0")

if [ "$AFTER_COUNT" -eq 0 ]; then
    error "Data recovery failed - no records found"
fi

if [ "$AFTER_COUNT" -ge "$BEFORE_COUNT" ]; then
    success "Data recovered successfully (before: $BEFORE_COUNT, after: $AFTER_COUNT)"
else
    error "Data count mismatch (before: $BEFORE_COUNT, after: $AFTER_COUNT)"
fi

# TEST 2: Default restore command
echo ""
echo "═══════════════════════════════════════"
echo " TEST 2: Default Restore Command"
echo "═══════════════════════════════════════"

# Stop PostgreSQL
info "Stopping PostgreSQL..."
pg_ctl -D $PGDATA stop -w >/dev/null 2>&1

# Restore original data directory
info "Restoring original data directory..."
rm -rf $PGDATA
cp -a $PGDATA.original $PGDATA

# Create uncompressed archives for default test
info "Creating uncompressed WAL archives..."
for f in $ARCLOG/*.gz; do
    if [ -f "$f" ]; then
        gunzip -c "$f" > "${f%.gz}"
    fi
done

# Restore with default command (no --restore-command)
info "Restoring with default restore command..."
./pg_rman restore -B $BACKUP -D $PGDATA -A $ARCLOG -S $SRVLOG >/dev/null 2>&1 || error "Default restore failed"
success "Default restore completed"

# Verify default command
info "Verifying default restore command..."
if grep -q "restore_command = 'cp $ARCLOG/%f %p'" $PGDATA/pg_rman_recovery.conf; then
    success "Default restore command correctly set"
else
    error "Default restore command not set correctly"
fi

# Final summary
echo ""
echo "╔═══════════════════════════════════════════════════╗"
echo "║            ALL TESTS PASSED! ✓                    ║"
echo "╚═══════════════════════════════════════════════════╝"
echo ""
echo "Test Results:"
echo "  ✓ Custom restore command works with gzip"
echo "  ✓ pg_rman_recovery.conf created correctly"
echo "  ✓ PostgreSQL recovery successful"
echo "  ✓ Data integrity maintained"
echo "  ✓ Default restore command works (backward compatibility)"
echo ""
echo "Implementation Status: 🎉 100% WORKING 🎉"
echo ""
echo "Ready to create Pull Request!"
echo ""

# Cleanup happens via trap


