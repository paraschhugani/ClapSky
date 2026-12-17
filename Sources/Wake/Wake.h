#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef struct CSWake CSWake;
CSWake *cs_wake_create(const char *modelFolder);
void cs_wake_destroy(CSWake *model);
int cs_wake_accept(CSWake *model, const float *samples, int count);
#ifdef __cplusplus
}
#endif
