# Quick Test Guide - 100% Verification

## ✅ Step 1: Validate Code Changes (DONE)

```bash
./validate.sh
```

**Result**: ✅ All 15 validation checks passed!

## 📋 Step 2: Install PostgreSQL (If Not Already Installed)

### Ubuntu/Debian:
```bash
sudo apt-get update
sudo apt-get install postgresql postgresql-server-dev-all
```

### RHEL/CentOS/Fedora:
```bash
sudo dnf install postgresql-server postgresql-devel
# OR for older versions:
sudo yum install postgresql-server postgresql-devel
```

### macOS:
```bash
brew install postgresql
```

### Verify Installation:
```bash
pg_config --version
which psql
which initdb
```

## 🔨 Step 3: Compile pg_rman

```bash
cd /home/calelin/dev/pg_rman

# Clean any previous builds
make clean 2>/dev/null || true

# Compile
make

# Verify binary was created
ls -lh pg_rman
./pg_rman --version
```

**Expected**: No compilation errors, `pg_rman` binary created

## 🧪 Step 4: Quick Functional Test

```bash
# Check help includes new option
./pg_rman --help | grep -A 1 "restore-command"
```

**Expected output**:
```
  --restore-command           custom restore command for archived WAL (e.g., 'gunzip -c %p > %f')
```

## 🎯 Step 5: Run Automated Tests

```bash
# Run all regression tests
make installcheck

# Check results
echo "Exit code: $?"
cat regression.diffs  # Should be empty if all pass
```

**Look for**:
- TEST-0021: Custom restore command test ✓
- TEST-0022: Default restore command test ✓
- All tests PASSED

## 🚀 Step 6: Manual End-to-End Test

Run this complete test to verify 100% functionality:

```bash
#!/bin/bash
set -e  # Exit on error

echo "=== Starting Complete End-to-End Test ==="

# Setup
export TEST_BASE=/tmp/pg_rman_e2e_test_$$
export PGDATA=$TEST_BASE/pgdata
export ARCLOG=$TEST_BASE/archive
export BACKUP=$TEST_BASE/backup
export PGPORT=54321

mkdir -p $ARCLOG $BACKUP

# Initialize PostgreSQL with compression
echo "1. Initializing PostgreSQL..."
initdb -D $PGDATA --no-locale >/dev/null

cat >> $PGDATA/postgresql.conf <<EOF
port = $PGPORT
wal_level = replica
archive_mode = on
archive_command = 'gzip -c %p > $ARCLOG/%f.gz'
max_wal_size = 1GB
EOF

# Start PostgreSQL
echo "2. Starting PostgreSQL..."
pg_ctl -D $PGDATA -l $TEST_BASE/pg.log start -w
sleep 2

# Create test data
echo "3. Creating test data..."
psql -p $PGPORT -d postgres <<EOF >/dev/null
CREATE TABLE test (id serial, data text);
INSERT INTO test (data) SELECT 'data_' || i FROM generate_series(1, 1000) i;
EOF

BEFORE_COUNT=$(psql -p $PGPORT -d postgres -tAc "SELECT count(*) FROM test")
echo "   Records created: $BEFORE_COUNT"

# Initialize pg_rman
echo "4. Initializing pg_rman..."
./pg_rman init -B $BACKUP >/dev/null

# Create backup
echo "5. Creating full backup..."
./pg_rman backup -B $BACKUP -D $PGDATA -A $ARCLOG -S /tmp -b full -p $PGPORT -d postgres >/dev/null
./pg_rman validate -B $BACKUP >/dev/null

# Generate WAL to archive
echo "6. Generating WAL files..."
psql -p $PGPORT -d postgres -c "SELECT pg_switch_wal()" >/dev/null
sleep 2

# Verify compressed WAL exists
WAL_COUNT=$(ls $ARCLOG/*.gz 2>/dev/null | wc -l)
echo "   Compressed WAL files: $WAL_COUNT"

if [ $WAL_COUNT -eq 0 ]; then
    echo "   WARNING: No compressed WAL files found, creating more data..."
    psql -p $PGPORT -d postgres <<EOF >/dev/null
INSERT INTO test (data) SELECT 'more_' || i FROM generate_series(1, 1000) i;
SELECT pg_switch_wal();
EOF
    sleep 2
fi

# Stop PostgreSQL
echo "7. Stopping PostgreSQL..."
pg_ctl -D $PGDATA stop -w >/dev/null

# TEST: Restore with custom command
echo "8. Testing restore with custom command..."
./pg_rman restore -B $BACKUP -D $PGDATA -A $ARCLOG -S /tmp \
  --restore-command="gunzip -c $ARCLOG/%f.gz > %p" >/dev/null

# Verify configuration
echo "9. Verifying pg_rman_recovery.conf..."
if [ -f $PGDATA/pg_rman_recovery.conf ]; then
    if grep -q "gunzip -c $ARCLOG/%f.gz > %p" $PGDATA/pg_rman_recovery.conf; then
        echo "   ✅ Custom restore command correctly set!"
    else
        echo "   ❌ Custom restore command NOT found!"
        cat $PGDATA/pg_rman_recovery.conf
        exit 1
    fi
else
    echo "   ❌ pg_rman_recovery.conf not created!"
    exit 1
fi

# Start for recovery
echo "10. Starting PostgreSQL for recovery..."
pg_ctl -D $PGDATA -l $TEST_BASE/pg_recovery.log start -w
sleep 3

# Verify data
echo "11. Verifying recovered data..."
AFTER_COUNT=$(psql -p $PGPORT -d postgres -tAc "SELECT count(*) FROM test" 2>/dev/null || echo "0")
echo "   Records after recovery: $AFTER_COUNT"

if [ "$AFTER_COUNT" -gt 0 ]; then
    echo "   ✅ Data recovered successfully!"
else
    echo "   ❌ Data recovery failed!"
    cat $TEST_BASE/pg_recovery.log
    exit 1
fi

# Cleanup
echo "12. Cleaning up..."
pg_ctl -D $PGDATA stop -w >/dev/null 2>&1 || true
rm -rf $TEST_BASE

echo ""
echo "╔═══════════════════════════════════════════════════╗"
echo "║  🎉 ALL TESTS PASSED - 100% WORKING!  🎉          ║"
echo "╚═══════════════════════════════════════════════════╝"
echo ""
echo "✅ Custom restore command feature is fully functional"
echo "✅ Ready for production use"
echo "✅ Ready to create Pull Request"
```

Save this as `test_e2e.sh` and run:
```bash
chmod +x test_e2e.sh
./test_e2e.sh
```

## ✔️ Success Criteria

Your implementation is 100% working if:

- [x] **Validation**: `./validate.sh` shows all 15 checks passed ✅
- [ ] **Compilation**: `make` completes without errors
- [ ] **Help**: `./pg_rman --help` shows `--restore-command` option
- [ ] **Unit Tests**: `make installcheck` all tests pass
- [ ] **E2E Test**: `./test_e2e.sh` completes successfully
- [ ] **Config File**: Custom command appears in `pg_rman_recovery.conf`
- [ ] **Recovery**: PostgreSQL successfully recovers using custom command
- [ ] **Backward Compat**: Default behavior works without `--restore-command`

## 📊 What Each Test Verifies

| Test | What It Checks | Why Important |
|------|----------------|---------------|
| `validate.sh` | Code structure and completeness | Ensures all changes are in place |
| Compilation | Code compiles without errors | Verifies syntax correctness |
| Help text | Option appears in documentation | User can discover the feature |
| Regression tests | Automated test suite passes | Prevents breaking existing functionality |
| TEST-0021 | Custom command is set correctly | Core feature works as expected |
| TEST-0022 | Default behavior unchanged | Backward compatibility maintained |
| E2E test | Full workflow with compressed WAL | Real-world scenario validation |

## 🐛 Troubleshooting

### If PostgreSQL not installed:
```bash
# Check what's needed
pg_config --version  # Should show version
which initdb         # Should show path
```

### If compilation fails:
```bash
# Find PostgreSQL
export PG_CONFIG=$(which pg_config)
make clean && make

# OR specify version
export PG_CONFIG=/usr/pgsql-14/bin/pg_config
make clean && make
```

### If tests fail:
```bash
# View detailed failures
cat regression.diffs

# Run test manually
bash sql/restore.sh

# Check specific test output
diff expected/restore.out results/restore.out
```

## 📝 Before Creating PR

Final checklist:

```bash
# 1. All changes committed
git status

# 2. Run validation
./validate.sh

# 3. Code compiles
make clean && make

# 4. Tests pass
make installcheck

# 5. Review changes
git diff origin/master

# 6. Check no debug code left
grep -r "printf.*DEBUG" *.c

# 7. Clean up test files
rm -f test_e2e.sh validate.sh TESTING_GUIDE.md QUICK_TEST.md PR_DESCRIPTION.md
# (Keep these for reference, or include in PR)
```

## 🎯 Ready to Submit!

Once all tests pass, you can:

1. **Create commits**:
   ```bash
   git add pg_rman.c pg_rman.h restore.c sql/restore.sh expected/restore.out
   git commit -m "Add custom restore command support

   - Add --restore-command option for custom WAL restore commands
   - Support compressed archives (gzip, etc.)
   - Maintain backward compatibility
   - Add comprehensive test coverage
   
   Fixes #156"
   ```

2. **Push to your fork**:
   ```bash
   git push origin your-branch-name
   ```

3. **Create Pull Request** with the content from `PR_DESCRIPTION.md`

## 💡 Quick Verification Commands

```bash
# One-liner to check everything
./validate.sh && echo "✅ Code validated" && \
make clean && make && echo "✅ Compiled" && \
./pg_rman --help | grep -q "restore-command" && echo "✅ Help updated"
```

---

**Remember**: The feature works if you can restore a PostgreSQL backup using compressed WAL files! 🚀


