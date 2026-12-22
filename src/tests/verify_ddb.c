#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <discodb.h>
#include <fcntl.h>
#include <ddb_internal.h>

/*
 * Opens an existing discodb and inspects it: the tools that write a database
 * (ddb_merge, ddb_invert, ...) only report whether they exited cleanly, so this
 * reads the result back and asserts that a key resolves to the values it should.
 *
 * Usage: verify_ddb disco.ddb key [ expected_value, ... ]
 * Exits non-zero if the key is missing or any expected value is absent.
 */

#define FEAT(x) (long long unsigned int)feat[x]

static const char yes[] = "true";
static const char no[] = "false";
const char *boolstr(int boolean) { return boolean ? yes: no; }

static void print_info(struct ddb *db)
{
    ddb_features_t feat;
    ddb_features(db, feat);
    printf("Total size:              %llu bytes\n", FEAT(DDB_TOTAL_SIZE));
    printf("Number of keys:          %llu\n", FEAT(DDB_NUM_KEYS));
    printf("Number of items:         %llu\n", FEAT(DDB_NUM_VALUES));
    printf("Number of unique values: %llu\n", FEAT(DDB_NUM_UNIQUE_VALUES));
    printf("Key hash:                %s\n", ddb_hash_algo_name(db));
    printf("Compressed?              %s\n", boolstr(feat[DDB_IS_COMPRESSED]));
    printf("Hashed?                  %s\n", boolstr(feat[DDB_IS_HASHED]));
    printf("Multiset?                %s\n", boolstr(feat[DDB_IS_MULTISET]));
}

static struct ddb *open_discodb(const char *file)
{
    struct ddb *db;
    int fd;

    if (!(db = ddb_new())){
        fprintf(stderr, "Couldn't initialize discodb: Out of memory\n");
        exit(1);
    }
    if ((fd = open(file, O_RDONLY)) == -1){
        fprintf(stderr, "Couldn't open discodb %s\n", file);
        exit(1);
    }
    if (ddb_load(db, fd)){
        const char *err;
        ddb_error(db, &err);
        fprintf(stderr, "Invalid discodb in %s: %s\n", file, err);
        exit(1);
    }
    return db;
}

/* returns non-zero if value is one of the values of key */
static int has_value(struct ddb *db,
                     const struct ddb_entry *key,
                     const char *value)
{
    struct ddb_cursor *cur = ddb_getitem(db, key);
    const struct ddb_entry *e;
    uint32_t len = strlen(value);
    int err = 0, found = 0;

    if (!cur){
        const char *errstr;
        ddb_error(db, &errstr);
        fprintf(stderr, "Lookup of '%.*s' failed: %s\n",
                key->length, key->data, errstr);
        exit(1);
    }
    if (ddb_notfound(cur)){
        fprintf(stderr, "Key '%.*s' not found\n", key->length, key->data);
        exit(1);
    }
    while ((e = ddb_next(cur, &err)))
        if (e->length == len && !memcmp(e->data, value, len))
            found = 1;
    if (err){
        fprintf(stderr, "Cursor failed: out of memory\n");
        exit(1);
    }
    ddb_free_cursor(cur);
    return found;
}

int main(int argc, char **argv)
{
    if (argc < 3){
        fprintf(stderr, "%s", "Usage:\n");
        fprintf(stderr, "%s %s", argv[0], "disco.ddb key [ expected_value, ... ]\n");
        exit(1);
    }

    const char *ddbfile = argv[1];
    struct ddb *db = open_discodb(ddbfile);
    struct ddb_entry key = {.data = argv[2], .length = strlen(argv[2])};
    int missing = 0;

    printf("Inspecting %s\n", ddbfile);
    print_info(db);

    for (int i = 3; i < argc; i++){
        if (has_value(db, &key, argv[i]))
            printf("Ok!  '%.*s' -> '%s'\n", key.length, key.data, argv[i]);
        else {
            fprintf(stderr, "Missing: '%.*s' -> '%s'\n",
                    key.length, key.data, argv[i]);
            ++missing;
        }
    }

    /* with no expected values given, existence of the key is the assertion */
    if (argc == 3){
        struct ddb_cursor *cur = ddb_getitem(db, &key);
        if (!cur || ddb_notfound(cur)){
            fprintf(stderr, "Key '%.*s' not found\n", key.length, key.data);
            exit(1);
        }
        printf("Ok!  '%.*s' has %llu values\n",
               key.length, key.data,
               (long long unsigned int)ddb_resultset_size(cur));
        ddb_free_cursor(cur);
    }

    ddb_free(db);

    if (missing){
        fprintf(stderr, "%d expected value(s) missing from %s\n", missing, ddbfile);
        exit(1);
    }
    return 0;
}
