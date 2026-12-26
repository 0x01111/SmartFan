/*
 * smc_tool.c - Lightweight native AppleSMC reader/writer for Intel Macs
 *
 * Commands:
 *   smc-tool status              Print JSON of fans and temperature sensors
 *   smc-tool set <fan> <rpm>     Force fan <fan> to <rpm> (clamped to min/max, requires root)
 *   smc-tool auto                Restore all fans to Apple SMC auto control (requires root)
 *   smc-tool read <key>          Read a raw 4-char SMC key
 */

#include <IOKit/IOKitLib.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define KERNEL_INDEX_SMC 2
#define SMC_CMD_READ_BYTES 5
#define SMC_CMD_WRITE_BYTES 6
#define SMC_CMD_READ_KEYINFO 9

typedef struct {
    uint8_t major;
    uint8_t minor;
    uint8_t build;
    uint8_t reserved[1];
    uint16_t release;
} SMCKeyData_vers_t;

typedef struct {
    uint16_t version;
    uint16_t length;
    uint32_t cpuPLimit;
    uint32_t gpuPLimit;
    uint32_t memPLimit;
} SMCKeyData_pLimitData_t;

typedef struct {
    uint32_t dataSize;
    uint32_t dataType;
    uint8_t dataAttributes;
} SMCKeyData_keyInfo_t;

typedef struct {
    uint32_t key;
    SMCKeyData_vers_t vers;
    SMCKeyData_pLimitData_t pLimitData;
    SMCKeyData_keyInfo_t keyInfo;
    uint8_t result;
    uint8_t status;
    uint8_t data8;
    uint32_t data32;
    uint8_t bytes[32];
} SMCKeyData_t;

typedef struct {
    char key[5];
    uint32_t dataSize;
    char dataType[5];
    uint8_t bytes[32];
} SMCVal_t;

static uint32_t str_to_u32(const char *str) {
    uint32_t val = 0;
    for (int i = 0; i < 4; i++) {
        val = (val << 8) | (uint8_t)(str[i] ? str[i] : ' ');
    }
    return val;
}

static void u32_to_str(uint32_t val, char out[5]) {
    out[0] = (char)((val >> 24) & 0xFF);
    out[1] = (char)((val >> 16) & 0xFF);
    out[2] = (char)((val >> 8) & 0xFF);
    out[3] = (char)(val & 0xFF);
    out[4] = '\0';
}

static io_connect_t smc_open(void) {
    CFMutableDictionaryRef matching = IOServiceMatching("AppleSMC");
    if (!matching) return 0;

    io_service_t service = IOServiceGetMatchingService(0, matching);
    if (!service) return 0;

    io_connect_t conn = 0;
    kern_return_t kr = IOServiceOpen(service, mach_task_self(), 0, &conn);
    IOObjectRelease(service);
    if (kr != kIOReturnSuccess) return 0;
    return conn;
}

static kern_return_t smc_call(io_connect_t conn, SMCKeyData_t *in, SMCKeyData_t *out) {
    size_t out_size = sizeof(SMCKeyData_t);
    return IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, in, sizeof(SMCKeyData_t), out, &out_size);
}

static int smc_read_key(io_connect_t conn, const char *key, SMCVal_t *val) {
    SMCKeyData_t in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));
    memset(val, 0, sizeof(*val));

    in.key = str_to_u32(key);
    in.data8 = SMC_CMD_READ_KEYINFO;

    kern_return_t kr = smc_call(conn, &in, &out);
    if (kr != kIOReturnSuccess || out.result != 0) return -1;

    val->dataSize = out.keyInfo.dataSize;
    if (val->dataSize == 0 || val->dataSize > 32) return -1;
    u32_to_str(out.keyInfo.dataType, val->dataType);
    strncpy(val->key, key, 4);
    val->key[4] = '\0';

    in.keyInfo.dataSize = val->dataSize;
    in.data8 = SMC_CMD_READ_BYTES;
    memset(&out, 0, sizeof(out));

    kr = smc_call(conn, &in, &out);
    if (kr != kIOReturnSuccess || out.result != 0) return -1;

    memcpy(val->bytes, out.bytes, val->dataSize);
    return 0;
}

static int smc_write_key(io_connect_t conn, const char *key, const uint8_t *bytes, uint32_t size) {
    SMCKeyData_t in, out;
    memset(&in, 0, sizeof(in));
    memset(&out, 0, sizeof(out));

    in.key = str_to_u32(key);
    in.data8 = SMC_CMD_READ_KEYINFO;
    kern_return_t kr = smc_call(conn, &in, &out);
    if (kr != kIOReturnSuccess || out.result != 0) return -1;

    if (out.keyInfo.dataSize != size) return -2;

    in.data8 = SMC_CMD_WRITE_BYTES;
    in.keyInfo.dataSize = size;
    memcpy(in.bytes, bytes, size);
    memset(&out, 0, sizeof(out));

    kr = smc_call(conn, &in, &out);
    if (kr != kIOReturnSuccess || out.result != 0) return -3;
    return 0;
}

static double decode_fpe2(const SMCVal_t *v) {
    if (v->dataSize < 2) return -1.0;
    uint16_t raw = ((uint16_t)v->bytes[0] << 8) | v->bytes[1];
    return (double)raw / 4.0;
}

static double decode_sp78(const SMCVal_t *v) {
    if (v->dataSize < 2) return -999.0;
    int16_t raw = (int16_t)(((uint16_t)v->bytes[0] << 8) | v->bytes[1]);
    return (double)raw / 256.0;
}

static uint16_t decode_ui16(const SMCVal_t *v) {
    if (v->dataSize == 1) return v->bytes[0];
    if (v->dataSize >= 2) return ((uint16_t)v->bytes[0] << 8) | v->bytes[1];
    return 0;
}

static int read_temp(io_connect_t conn, const char *key, double *out_temp) {
    SMCVal_t v;
    if (smc_read_key(conn, key, &v) != 0) return -1;
    if (strcmp(v.dataType, "sp78") != 0) return -1;
    double t = decode_sp78(&v);
    if (t < -10.0 || t > 130.0) return -1;
    *out_temp = t;
    return 0;
}

static int cmd_status(io_connect_t conn) {
    SMCVal_t v;
    int fan_count = 0;
    if (smc_read_key(conn, "FNum", &v) == 0 && v.dataSize >= 1) {
        fan_count = v.bytes[0];
    }

    uint16_t force_bits = 0;
    if (smc_read_key(conn, "FS! ", &v) != 0 || v.dataSize != 2) return 1;
    force_bits = decode_ui16(&v);

    if (fan_count < 1 || fan_count > 10) return 1;
    printf("{\n");
    printf("  \"force_bits\": %u,\n", force_bits);
    printf("  \"fans\": [\n");
    for (int i = 0; i < fan_count; i++) {
        char k_ac[5], k_mn[5], k_mx[5], k_tg[5], k_id[5];
        snprintf(k_ac, sizeof(k_ac), "F%dAc", i);
        snprintf(k_mn, sizeof(k_mn), "F%dMn", i);
        snprintf(k_mx, sizeof(k_mx), "F%dMx", i);
        snprintf(k_tg, sizeof(k_tg), "F%dTg", i);
        snprintf(k_id, sizeof(k_id), "F%dID", i);

        double ac = 0, mn = 0, mx = 0, tg = 0;
        char name[32] = "Fan";
        if (smc_read_key(conn, k_ac, &v) == 0) ac = decode_fpe2(&v);
        if (smc_read_key(conn, k_mn, &v) == 0) mn = decode_fpe2(&v);
        if (smc_read_key(conn, k_mx, &v) == 0) mx = decode_fpe2(&v);
        if (smc_read_key(conn, k_tg, &v) == 0) tg = decode_fpe2(&v);
        if (smc_read_key(conn, k_id, &v) == 0 && v.dataSize >= 16) {
            size_t len = v.dataSize - 4;
            if (len >= sizeof(name)) len = sizeof(name) - 1;
            memcpy(name, v.bytes + 4, len);
            name[len] = '\0';
            for (int j = (int)strlen(name) - 1; j >= 0 && name[j] == ' '; j--) {
                name[j] = '\0';
            }
        }

        int forced = (force_bits & (1u << i)) ? 1 : 0;
        printf("    {\"id\": %d, \"name\": \"%s\", \"actual\": %.1f, \"min\": %.1f, \"max\": %.1f, \"target\": %.1f, \"forced\": %s}%s\n",
               i, name, ac, mn, mx, tg, forced ? "true" : "false",
               (i + 1 < fan_count) ? "," : "");
    }
    printf("  ],\n");

    const char *sensor_keys[] = {
        "TC1C", "TC2C", "TC3C", "TC4C",
        "TC0E", "TC0F", "TC0P",
        "TCGC", "TCSA", "TPCD",
        "Th1H", "Th2H",
        "TH0a", "TH0b", "TH0c", "TH0P",
        "Ts0P", "Ts1P",
        "TB0T", "TB1T", "TB2T",
        "TW0P"
    };
    int num_sensors = (int)(sizeof(sensor_keys) / sizeof(sensor_keys[0]));

    printf("  \"sensors\": {\n");
    int first = 1;
    for (int i = 0; i < num_sensors; i++) {
        double t = 0.0;
        if (read_temp(conn, sensor_keys[i], &t) == 0) {
            if (!first) printf(",\n");
            printf("    \"%s\": %.2f", sensor_keys[i], t);
            first = 0;
        }
    }
    printf("\n  }\n");
    printf("}\n");
    return 0;
}

static int cmd_set(io_connect_t conn, int fan_idx, double rpm) {
    if (fan_idx < 0 || fan_idx > 7) {
        fprintf(stderr, "Invalid fan index: %d\n", fan_idx);
        return 1;
    }

    char k_mn[5], k_mx[5], k_tg[5];
    snprintf(k_mn, sizeof(k_mn), "F%dMn", fan_idx);
    snprintf(k_mx, sizeof(k_mx), "F%dMx", fan_idx);
    snprintf(k_tg, sizeof(k_tg), "F%dTg", fan_idx);

    SMCVal_t v_mn, v_mx, v_fs;
    if (smc_read_key(conn, k_mn, &v_mn) != 0 || smc_read_key(conn, k_mx, &v_mx) != 0) {
        fprintf(stderr, "Failed to read min/max for fan %d\n", fan_idx);
        return 1;
    }

    double mn = decode_fpe2(&v_mn);
    double mx = decode_fpe2(&v_mx);
    if (rpm < mn) rpm = mn;
    if (rpm > mx) rpm = mx;

    uint16_t force_bits = 0;
    if (smc_read_key(conn, "FS! ", &v_fs) != 0 || v_fs.dataSize != 2) return 1;
    force_bits = decode_ui16(&v_fs);
    uint16_t new_force = force_bits | (uint16_t)(1u << fan_idx);
    if (new_force != force_bits) {
        uint8_t fs_bytes[2] = {(uint8_t)(new_force >> 8), (uint8_t)(new_force & 0xFF)};
        int rc = smc_write_key(conn, "FS! ", fs_bytes, 2);
        if (rc != 0) {
            fprintf(stderr, "Failed to write FS!  (err=%d, need root?)\n", rc);
            return 1;
        }
    }

    uint16_t raw_rpm = (uint16_t)llround(rpm * 4.0);
    uint8_t tg_bytes[2] = {(uint8_t)(raw_rpm >> 8), (uint8_t)(raw_rpm & 0xFF)};
    int rc = smc_write_key(conn, k_tg, tg_bytes, 2);
    if (rc != 0) {
        fprintf(stderr, "Failed to write %s (err=%d, need root?)\n", k_tg, rc);
        return 1;
    }

    return 0;
}

static int cmd_auto(io_connect_t conn) {
    uint8_t zero[2] = {0, 0};
    int rc = smc_write_key(conn, "FS! ", zero, 2);
    SMCVal_t flags;
    if (rc != 0 || smc_read_key(conn, "FS! ", &flags) != 0 ||
        flags.dataSize != 2 || decode_ui16(&flags) != 0) {
        fprintf(stderr, "Automatic fan control not confirmed\n");
        return 1;
    }
    return 0;
}

static int cmd_read(io_connect_t conn, const char *key) {
    SMCVal_t v;
    if (smc_read_key(conn, key, &v) != 0) {
        fprintf(stderr, "Failed to read key '%s'\n", key);
        return 1;
    }
    printf("%s (%s, %u bytes): ", v.key, v.dataType, v.dataSize);
    if (strcmp(v.dataType, "sp78") == 0) {
        printf("%.2f C\n", decode_sp78(&v));
    } else if (strcmp(v.dataType, "fpe2") == 0) {
        printf("%.1f RPM\n", decode_fpe2(&v));
    } else if (strcmp(v.dataType, "ui16") == 0 || strcmp(v.dataType, "ui8 ") == 0) {
        printf("%u\n", decode_ui16(&v));
    } else {
        for (uint32_t i = 0; i < v.dataSize; i++) printf("%02x", v.bytes[i]);
        printf("\n");
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "Usage: %s <status|set <fan> <rpm>|auto|read <key>>\n", argv[0]);
        return 2;
    }

    io_connect_t conn = smc_open();
    if (!conn) {
        fprintf(stderr, "Failed to open AppleSMC service\n");
        return 1;
    }

    int rc = 0;
    if (strcmp(argv[1], "status") == 0) {
        rc = cmd_status(conn);
    } else if (strcmp(argv[1], "set") == 0 && argc == 4) {
        rc = cmd_set(conn, atoi(argv[2]), atof(argv[3]));
    } else if (strcmp(argv[1], "auto") == 0) {
        rc = cmd_auto(conn);
    } else if (strcmp(argv[1], "read") == 0 && argc == 3) {
        rc = cmd_read(conn, argv[2]);
    } else {
        fprintf(stderr, "Invalid arguments\n");
        rc = 2;
    }

    IOServiceClose(conn);
    return rc;
}
