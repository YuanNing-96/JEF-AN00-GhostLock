/*
 * OXF-AN00 target entry.
 *
 * src/common.h does `#include "offset.h"`.  Quoted includes resolve to the
 * directory of the including file first, so every file in this directory picks
 * THIS offset.h up (and therefore target.h) regardless of -I order.  That
 * pins the target: without it, a stale src/offset.h could silently select
 * another machine's offset table.
 */
#include "target.h"
