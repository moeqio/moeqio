#include "subscription.h"
#include <stdlib.h>

void ct_destroy(ct_registration *r) { free(r); }
