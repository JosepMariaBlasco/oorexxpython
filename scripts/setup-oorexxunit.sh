#!/usr/bin/env bash
# setup-oorexxunit.sh: fetch ooRexx's own test framework (ooRexxUnit) into
# $ORXPY_WORK/oorexxunit/ (ORXPY_WORK: the directory that contains the clone),
# from the newest test/trunk (nothing pinned while ooRexx 5.3.0 is in alpha).
# It is not part of this repository: it is CPL 1.0 (ooRexx's licence) and is
# obtained on demand, as ooRexx.
#
#   OOREXXUNIT_REV  a revision of test/trunk (default: the newest; HEAD too;
#                   the CI gives the one its sources job took)
#   OOREXXUNIT_DIR  target directory (default $ORXPY_WORK/oorexxunit)
#
# Files: OOREXXUNIT.CLS (test/trunk/framework), ooTest.frm, worker.rex and
# testOORexx.rex (test/trunk).  Used by tests/run.sh.  Fetched with curl over
# SourceForge's Subversion HTTP interface (the same bytes as `svn export`), so
# no Subversion client is needed (only to name HEAD's revision, if there is
# one).
set -euo pipefail
WORK=${ORXPY_WORK:-$(cd "$(dirname "$0")/../.." && pwd)}   # the directory that contains the clone
DIR=${OOREXXUNIT_DIR:-$WORK/oorexxunit}
BASE=https://svn.code.sf.net/p/oorexx/code-0
REV=${OOREXXUNIT_REV:-HEAD}
if [ "$REV" = HEAD ] && command -v svn > /dev/null; then
  REV=$(svn info --show-item last-changed-revision "$BASE/test/trunk")
fi
case "$REV" in
  HEAD) SVN="$BASE/test/trunk" ;;
  *[!0-9]*|'') echo "setup-oorexxunit.sh: not a revision: \"$REV\"" >&2; exit 2 ;;
  *) SVN="$BASE/!svn/bc/$REV/test/trunk" ;;
esac
mkdir -p "$DIR"
get() { curl -sSfL --retry 3 -o "$DIR/$(basename "$1")" "$SVN/$1"; }
get framework/OOREXXUNIT.CLS
for f in ooTest.frm worker.rex testOORexx.rex CPLv1.0.txt; do get "$f"; done
echo "ooRexxUnit (test/trunk r$REV) in $DIR"
