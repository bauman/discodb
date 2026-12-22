
#include <string.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

#include <cmph.h>

#include <discodb.h>
#include <ddb_map.h>
#include <ddb_cmph.h>

/* Supported minimal perfect hash algorithms, best first: index 0 is what
 * DDB_OPT_HASH_DEFAULT resolves to. cmph's BMZ8 (256 keys max), BRZ
 * (external memory) and FCH (build time grows superlinearly and fails
 * outright on large key sets) are deliberately not offered, and neither
 * are the *_PH variants, which are not minimal - see discodb.h. */
static const struct ddb_hash_algo{
    const char *name;
    uint64_t flag;
    CMPH_ALGO algo;
} HASH_ALGOS[] = {
    {"bdz", DDB_OPT_HASH_BDZ, CMPH_BDZ},
    {"chd", DDB_OPT_HASH_CHD, CMPH_CHD},
    {"bmz", DDB_OPT_HASH_BMZ, CMPH_BMZ},
    {"chm", DDB_OPT_HASH_CHM, CMPH_CHM}
};

#define NUM_HASH_ALGOS (sizeof(HASH_ALGOS) / sizeof(HASH_ALGOS[0]))

int ddb_hash_algo_flag(const char *name, uint64_t *flag)
{
    uint32_t i;
    for (i = 0; i < NUM_HASH_ALGOS; i++)
        if (!strcmp(name, HASH_ALGOS[i].name)){
            *flag = HASH_ALGOS[i].flag;
            return 0;
        }
    return -1;
}

static const struct ddb_hash_algo *select_algo(uint64_t flags)
{
    const char *env = getenv("DDB_CMPH_ALGO");
    uint64_t want = flags & DDB_OPT_HASH_ALGO_MASK;
    uint32_t i;

    /* the environment wins, so a database can be rebuilt with a different
     * algorithm without rebuilding the caller */
    if (env){
        for (i = 0; i < NUM_HASH_ALGOS; i++)
            if (!strcmp(env, HASH_ALGOS[i].name))
                return &HASH_ALGOS[i];
        fprintf(stderr,
                "discodb: ignoring unknown DDB_CMPH_ALGO '%s'\n", env);
    }

    for (i = 0; i < NUM_HASH_ALGOS; i++)
        if (want == HASH_ALGOS[i].flag)
            return &HASH_ALGOS[i];

    return &HASH_ALGOS[0];
}

struct ddb_cmph_data {
  const struct ddb_map *map;
  struct ddb_map_cursor *cursor;
  char *buf;
  uint32_t buf_len;
  uint32_t hash_failed;
};

void xdispose(void *data, char *key, cmph_uint32 l) {}

void xrewind(void *data) {
  struct ddb_cmph_data *d = (struct ddb_cmph_data *) data;
  ddb_map_cursor_free(d->cursor);
  if (!(d->cursor = ddb_map_cursor_new(d->map)))
    d->hash_failed = 1;
}

int xread(void *data, char **p, cmph_uint32 *len) {
  struct ddb_cmph_data *d = (struct ddb_cmph_data *) data;
  struct ddb_entry key = {.data = NULL, .length = 0};

  *p = NULL;
  *len = 0;

  if (!d->cursor){
    d->hash_failed = 1;
    return 0;
  }
  if (!ddb_map_next_str(d->cursor, &key))
    /* keys exhausted */
    return 0;

  /* the buffer is kept across calls: it only ever grows */
  if (key.length > d->buf_len){
    char *buf = realloc(d->buf, key.length);
    if (!buf){
      d->hash_failed = 1;
      return 0;
    }
    d->buf = buf;
    d->buf_len = key.length;
  }

  memcpy(d->buf, key.data, key.length);
  *p = d->buf;
  *len = key.length;
  return *len;
}

char *ddb_build_cmph(const struct ddb_map *keys_map,
                     uint64_t flags,
                     uint32_t *size)
{
    const struct ddb_hash_algo *chosen = select_algo(flags);
    struct ddb_cmph_data data = {.map=keys_map,
                                 .cursor=ddb_map_cursor_new(keys_map),
                                 .buf=NULL,
                                 .buf_len=0,
                                 .hash_failed=0};

    cmph_io_adapter_t r;
    r.data = &data;
    r.nkeys = ddb_map_num_items(keys_map);
    r.read = xread;
    r.dispose = xdispose;
    r.rewind = xrewind;

    cmph_config_t *cmph = cmph_config_new(&r);
    if (!cmph){
        ddb_map_cursor_free(data.cursor);
        return NULL;
    }
    cmph_config_set_algo(cmph, chosen->algo);

    if (getenv("DDB_DEBUG_CMPH"))
        cmph_config_set_verbosity(cmph, 5);

    char *hash = NULL;
    cmph_t *g = cmph_new(cmph);

    /* not every cmph build ships every algorithm: rather than failing the
     * whole database, fall back to chd - the algorithm discodb used
     * unconditionally before the choice existed. An explicit request is
     * never silently substituted. */
    if (!g && !data.hash_failed && chosen == &HASH_ALGOS[0] &&
            !(flags & DDB_OPT_HASH_ALGO_MASK) && !getenv("DDB_CMPH_ALGO")){
        cmph_config_destroy(cmph);
        xrewind(&data);
        if (!(cmph = cmph_config_new(&r))){
            ddb_map_cursor_free(data.cursor);
            free(data.buf);
            *size = 0;
            return NULL;
        }
        cmph_config_set_algo(cmph, CMPH_CHD);
        g = cmph_new(cmph);
    }
    *size = 0;
    if (g && !data.hash_failed){
        *size = cmph_packed_size(g);
        if ((hash = malloc(*size)))
            cmph_pack(g, hash);
    }
    if (g)
        cmph_destroy(g);
    ddb_map_cursor_free(data.cursor);
    cmph_config_destroy(cmph);
    free(data.buf);
    return hash;
}
