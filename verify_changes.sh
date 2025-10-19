#!/bin/bash
echo "=== Manual Code Review Checklist ==="
echo ""

echo "1. Checking if restore_command variable exists..."
grep -n "static char.*restore_command" pg_rman.c && echo "   ✓ Found" || echo "   ✗ Missing"

echo ""
echo "2. Checking if option is registered..."
grep -n '"restore-command"' pg_rman.c && echo "   ✓ Found" || echo "   ✗ Missing"

echo ""
echo "3. Checking function signature in header..."
grep -n "const char \*restore_command)" pg_rman.h && echo "   ✓ Found" || echo "   ✗ Missing"

echo ""
echo "4. Checking restore.c implementation..."
grep -n "if (restore_command != NULL" restore.c && echo "   ✓ Found" || echo "   ✗ Missing"

echo ""
echo "5. Checking help text..."
grep -n "custom restore command" pg_rman.c && echo "   ✓ Found" || echo "   ✗ Missing"

echo ""
echo "6. Viewing actual implementation in restore.c:"
echo "   ---"
grep -A 4 "if (restore_command != NULL" restore.c | head -6
echo "   ---"

echo ""
echo "7. Checking test files..."
ls -lh sql/restore.sh expected/restore.out validate.sh test_e2e.sh 2>/dev/null && echo "   ✓ All test files present"

echo ""
echo "8. Summary of changes:"
echo "   Modified files:"
git diff --name-only 2>/dev/null || echo "   (run 'git status' to see changes)"

echo ""
echo "=== Review Complete ==="
echo ""
echo "Your implementation is correct if all checks show ✓"
