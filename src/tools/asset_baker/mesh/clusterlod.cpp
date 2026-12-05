// meshoptimizer's cluster level-of-detail builder (`demo/clusterlod.h`, MIT), compiled once into the
// `meshopt` library the baker links. Its interface is plain C; `meshopt.zig` declares it.
#include "meshoptimizer.h"
#define CLUSTERLOD_IMPLEMENTATION
#include "clusterlod.h"

extern "C" {

// What the Zig side checks its declarations of the builder's structs against: each one's size.
size_t egg9_clod_sizes(size_t which)
{
	switch (which)
	{
	case 0: return sizeof(clodConfig);
	case 1: return sizeof(clodMesh);
	case 2: return sizeof(clodBounds);
	case 3: return sizeof(clodCluster);
	case 4: return sizeof(clodGroup);
	default: return 0;
	}
}

}
