#include "smc_darwin.h"

#include <IOKit/IOKitLib.h>
#include <stdint.h>
#include <string.h>

// Request and reply of the AppleSMC user client. The kernel checks its size.
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} message;

enum { selector = 2, read_bytes = 5, read_index = 8, read_info = 9, max_sensors = 256 };

static io_connect_t connection;
static struct { uint32_t key, size; } sensors[max_sensors];
static int count;
static int intel;

static int call(message *request, message *reply) {
    size_t size = sizeof *reply;
    memset(reply, 0, sizeof *reply);
    return IOConnectCallStructMethod(connection, selector, request, sizeof *request, reply, &size) == kIOReturnSuccess
        && reply->result == 0;
}

static int describe(uint32_t key, message *reply) {
    message request = {.key = key, .command = read_info};
    return call(&request, reply);
}

static int fetch(uint32_t key, uint32_t size, message *reply) {
    message request = {.key = key, .info.size = size, .command = read_bytes};
    return call(&request, reply);
}

// The names vary by chip, and no fixed range covers them all. Apple silicon
// uses Tp and Te for its CPU cores. The set does not change while running.
static void discover(void) {
    message reply;
    if (describe('TC0P', &reply) && reply.info.type == 'sp78' && reply.info.size == 2) {
        sensors[0].key = 'TC0P';
        sensors[0].size = 2;
        count = intel = 1;
        return;
    }
    if (!fetch('#KEY', 4, &reply)) return;
    uint32_t total = (uint32_t)reply.bytes[0] << 24 | reply.bytes[1] << 16 | reply.bytes[2] << 8 | reply.bytes[3];
    for (uint32_t i = 0; i < total && i < 10000 && count < max_sensors; i++) {
        message request = {.command = read_index, .index = i};
        if (!call(&request, &reply)) continue;
        uint32_t key = reply.key;
        if (key >> 16 != 'Tp' && key >> 16 != 'Te') continue;
        if (!describe(key, &reply) || reply.info.type != 'flt ' || reply.info.size != 4) continue;
        sensors[count].key = key;
        sensors[count++].size = 4;
    }
}

double hottest_cpu(void) {
    // A few attempts, since the first one can fail right after the Mac wakes.
    static int attempts;
    if (count == 0 && attempts < 5) {
        attempts++;
        // MACH_PORT_NULL is the default main port on every macOS version.
        io_service_t smc = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("AppleSMC"));
        if (smc == 0) return 0;
        if (connection != 0 || IOServiceOpen(smc, mach_task_self(), 0, &connection) == kIOReturnSuccess) discover();
        IOObjectRelease(smc);
    }
    double hottest = 0;
    for (int i = 0; i < count; i++) {
        message reply;
        if (!fetch(sensors[i].key, sensors[i].size, &reply)) continue;
        double value;
        if (intel) {
            value = (int16_t)(reply.bytes[0] << 8 | reply.bytes[1]) / 256.0;
        } else {
            float celsius;
            memcpy(&celsius, reply.bytes, sizeof celsius);
            value = celsius;
            // A powered-down core reports exactly 40, and unused sensors are near zero.
            // A real 40.000 is rare, and then the other sensors are a fraction away.
            if (value == 40 || value < 15) continue;
        }
        if (value > hottest && value <= 130) hottest = value;
    }
    return hottest;
}
