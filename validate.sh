#!/bin/bash
# Quick validation script for pg_rman custom restore command feature

echo "=== pg_rman Custom Restore Command Validation ==="
echo ""

PASSED=0
FAILED=0

# Function to check and report
check() {
    if [ $1 -eq 0 ]; then
        echo "✓ $2"
        PASSED=$((PASSED + 1))
    else
        echo "✗ $2"
        FAILED=$((FAILED + 1))
    fi
}

# 1. Check source files exist
[ -f pg_rman.c ] && [ -f pg_rman.h ] && [ -f restore.c ]
check $? "Source files exist"

# 2. Check for restore_command variable in pg_rman.c
grep -q "static char.*restore_command" pg_rman.c
check $? "restore_command variable declared in pg_rman.c"

# 3. Check for restore_command option in options array
grep -q '"restore-command"' pg_rman.c
check $? "--restore-command option added to options array"

# 4. Check function signature updated in pg_rman.h
grep -q "const char \*restore_command" pg_rman.h
check $? "do_restore() signature updated in pg_rman.h"

# 5. Check function signature updated in restore.c
grep -q "const char \*restore_command)" restore.c
check $? "do_restore() signature updated in restore.c"

# 6. Check restore_command usage in create_recovery_configuration_file
grep -q "if (restore_command != NULL" restore.c
check $? "restore_command logic implemented in restore.c"

# 7. Check help text updated
grep -q "custom restore command" pg_rman.c
check $? "Help text includes custom restore command description"

# 8. Check test files
[ -f sql/restore.sh ] && [ -f expected/restore.out ]
check $? "Test files exist"

# 9. Check TEST-0021 added
grep -q "TEST-0021" sql/restore.sh
check $? "TEST-0021 added to test script"

# 10. Check TEST-0022 added  
grep -q "TEST-0022" sql/restore.sh
check $? "TEST-0022 added to test script"

# 11. Check expected output for TEST-0021
grep -q "TEST-0021" expected/restore.out
check $? "Expected output for TEST-0021 added"

# 12. Check expected output for TEST-0022
grep -q "TEST-0022" expected/restore.out
check $? "Expected output for TEST-0022 added"

# 13. Check for custom restore command test
grep -q "custom restore command test" sql/restore.sh
check $? "Custom restore command test implemented"

# 14. Check for default restore command test
grep -q "default restore command test" sql/restore.sh
check $? "Default restore command test implemented"

# 15. Check do_restore call passes restore_command (multiline)
grep -Pzo "do_restore\([^)]*restore_command" pg_rman.c > /dev/null 2>&1 || \
  grep -A 1 "do_restore" pg_rman.c | grep -q "restore_command"
check $? "do_restore() called with restore_command parameter"

echo ""
echo "=== Summary ==="
echo "Passed: $PASSED"
echo "Failed: $FAILED"
echo ""

if [ $FAILED -eq 0 ]; then
    echo "🎉 All validation checks passed!"
    echo ""
    echo "Next steps:"
    echo "1. Install PostgreSQL if not already installed"
    echo "2. Compile: make clean && make"
    echo "3. Run tests: make installcheck"
    echo "4. Follow TESTING_GUIDE.md for comprehensive testing"
    echo ""
    exit 0
else
    echo "⚠ Some validation checks failed!"
    echo "Please review the failed checks above."
    echo ""
    exit 1
fi

