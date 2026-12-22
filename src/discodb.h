
#ifndef __DISCODB_H__
#define __DISCODB_H__

#include <stdint.h>
#include <unistd.h>

#define DDB_MAX_NUM_VALUES 4294967295U
#define DDB_MAX_NUM_KEYS 4294967295U
#define DDB_HASH_MIN_KEYS 25

#define DDB_ERR_OUT_OF_MEMORY 1
#define DDB_ERR_QUERY_NOT_SUPPORTED 2
#define DDB_ERR_BUFFER_TOO_SMALL 3
#define DDB_ERR_BUFFER_NOT_DISCODB 4
#define DDB_ERR_INVALID_BUFFER_SIZE 5
#define DDB_ERR_STAT_FAILED 6
#define DDB_ERR_MMAP_FAILED 7
#define DDB_ERR_WRITEFAILED 8

#define DDB_OPT_DISABLE_COMPRESSION 1
#define DDB_OPT_UNIQUE_ITEMS 2

/* Minimal perfect hash algorithm used for the key index, selected through
 * the flags of ddb_cons_finalize(). The algorithm is recorded in the
 * database itself, so a database built with any of these can be read by
 * any build of libdiscodb - the choice is per-file, not per-reader.
 *
 * DDB_OPT_HASH_DEFAULT picks the algorithm that measures best overall
 * (currently bdz: smallest index and fastest lookups). Set DDB_CMPH_ALGO
 * in the environment to override the choice at runtime, which is the
 * easiest way to A/B a database without touching the caller.
 *
 * Only minimal perfect hash algorithms can be offered here: cmph's *_PH
 * variants return ids beyond num_keys, which the key ordering in
 * ddb_cons_finalize() and ddb_getitem() cannot represent. */
#define DDB_OPT_HASH_ALGO_MASK (15ULL << 8)
#define DDB_OPT_HASH_DEFAULT   (0ULL << 8)
#define DDB_OPT_HASH_BDZ       (1ULL << 8)
#define DDB_OPT_HASH_CHD       (2ULL << 8)
#define DDB_OPT_HASH_BMZ       (3ULL << 8)
#define DDB_OPT_HASH_CHM       (4ULL << 8)

struct ddb_cons;
struct ddb;
struct ddb_cursor;
struct ddb_view_cons;
struct ddb_view;

typedef uint64_t ddb_features_t[9];

enum ddb_features{
    DDB_NUM_KEYS,
    DDB_NUM_UNIQUE_VALUES,
    DDB_NUM_VALUES,

    DDB_TOTAL_SIZE,
    DDB_VALUES_SIZE,
    DDB_ITEMS_SIZE,

    DDB_IS_COMPRESSED,
    DDB_IS_HASHED,
    DDB_IS_MULTISET
};

struct ddb_entry{
    const char *data;
    uint32_t length;
};

struct ddb_query_term{
    struct ddb_entry key;
    int nnot;
};

struct ddb_query_clause{
    struct ddb_query_term *terms;
    uint32_t num_terms;
};

struct ddb_cons *ddb_cons_new(void);
struct ddb_cons *ddb_cons_ddb(struct ddb *db);
void ddb_cons_free(struct ddb_cons *cons);
int ddb_cons_merge(struct ddb_cons *outdb,
                   struct ddb      *indb,
                   const struct ddb_entry *explicit_value);
int ddb_cons_merge_inverted(struct ddb_cons *outdb,
                            struct ddb      *indb,
                            const struct ddb_entry *explicit_value);
int ddb_cons_add(struct ddb_cons *db,
            const struct ddb_entry *key,
            const struct ddb_entry *value);
char *ddb_cons_finalize(struct ddb_cons *cons, uint64_t *length, uint64_t flags);

struct ddb *ddb_new(void);
int ddb_load(struct ddb *db, int fd);
int ddb_loado(struct ddb *db, int fd, off_t);
int ddb_loads(struct ddb *db, const char *data, uint64_t length);
int ddb_dump(struct ddb *db, int fd);
char *ddb_dumps(struct ddb *db, uint64_t *length);

void ddb_features(const struct ddb *db, ddb_features_t features);

/* name of the hash algorithm a database was built with, or "none" if the
 * database is small enough to be scanned linearly (DDB_HASH_MIN_KEYS) */
const char *ddb_hash_algo_name(const struct ddb *db);

/* maps a name as reported by ddb_hash_algo_name() to its DDB_OPT_HASH_*
 * flag; returns -1 if the name is not a supported algorithm */
int ddb_hash_algo_flag(const char *name, uint64_t *flag);

struct ddb_cursor *ddb_keys(struct ddb *db);
struct ddb_cursor *ddb_values(struct ddb *db);
struct ddb_cursor *ddb_unique_values(struct ddb *db);
struct ddb_cursor *ddb_getitem(struct ddb *db,
    const struct ddb_entry *key);
struct ddb_cursor *ddb_query(struct ddb *db,
    const struct ddb_query_clause *clauses, uint32_t num_clauses);

void ddb_free(struct ddb *db);
int ddb_error(const struct ddb *db, const char **errstr);
int ddb_free_cursor(struct ddb_cursor *cur);
int ddb_notfound(const struct ddb_cursor *c);
const struct ddb_entry *ddb_next(struct ddb_cursor *cur, int *errcode);
uint64_t ddb_resultset_size(const struct ddb_cursor *cur);
uint64_t ddb_cursor_count(struct ddb_cursor *c, int *err);

struct ddb_view_cons *ddb_view_cons_new(void);
int ddb_view_cons_add(const struct ddb_view_cons *cons,
                      const struct ddb_entry *value);
struct ddb_view *ddb_view_cons_finalize(const struct ddb_view_cons *cons,
                                        struct ddb *db);
void ddb_view_cons_free(struct ddb_view_cons *cons);

void ddb_view_free(struct ddb_view *view);
struct ddb_cursor *ddb_query_view(struct ddb *db,
                                  const struct ddb_query_clause *clauses,
                                  uint32_t num_clauses,
                                  const struct ddb_view *view);
uint32_t ddb_view_size(const struct ddb_view *view);



#endif /* __DISCODB_H__ */
