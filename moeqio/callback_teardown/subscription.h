#pragma once
#include <stdint.h>
typedef struct ct_registration ct_registration;
uintptr_t ct_open(void);
void ct_retire(uintptr_t handle);
int32_t ct_take(uintptr_t handle);
/* Capture a strong reference before dispatch. Release each non-null token
 * once after last use, including when the callback is cancelled. */
ct_registration *ct_capture(void);
int32_t ct_post(ct_registration *token);
void ct_release(ct_registration *token);
