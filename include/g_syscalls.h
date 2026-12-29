/*
 *  QWProgs-QVM
 *  Copyright (C) 2004  [sd] angel
 *
 *  This code is based on Q3 VM code by Id Software, Inc.
 *
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License as published by
 *  the Free Software Foundation; either version 2 of the License, or
 *  (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
 *
 *
 *  $Id$
 */

int trap_GetApiVersion(void);
qbool trap_GetEntityToken(char *token, intptr_t size);
void trap_DPrintf(const char *fmt);
void trap_conprint(const char *fmt);

#define BPRINT_IGNOREINDEMO		(1<<0) // broad cast print will be not put in demo
#define BPRINT_IGNORECLIENTS	(1<<1) // broad cast print will not be seen by clients, but may be seen in demo
#define BPRINT_QTVONLY			(1<<2) // if broad cast print goes to demo, then it will be only qtv sream, but not file
#define BPRINT_IGNORECONSOLE	(1<<3) // broad cast print will not be put in server console
void trap_BPrint(intptr_t level, const char *fmt, intptr_t flags);

// trap_SPrint() flags
#define SPRINT_IGNOREINDEMO		(   1<<0) // do not put such message in mvd demo
void trap_SPrint(intptr_t edn, intptr_t level, const char *fmt, intptr_t flags);
void trap_CenterPrint(intptr_t edn, const char *fmt);
void trap_Error(const char *fmt);
int trap_spawn(void);
void trap_remove(intptr_t edn);
void trap_precache_sound(char *name);
void trap_precache_model(char *name);
int trap_precache_vwep_model(char *name);
void trap_setorigin(intptr_t edn, float origin_x, float origin_y, float origin_z);
void trap_setsize(intptr_t edn, float min_x, float min_y, float min_z, float max_x, float max_y,
					float max_z);
void trap_setmodel(intptr_t edn, char *model);
void trap_ambientsound(float pos_x, float pos_y, float pos_z, char *samp, float vol, float atten);
void trap_sound(intptr_t edn, intptr_t channel, char *samp, float vol, float att);
int trap_checkclient(void);
void trap_traceline(float v1_x, float v1_y, float v1_z, float v2_x, float v2_y, float v2_z,
					intptr_t nomonst, intptr_t edn);

#define STUFFCMD_IGNOREINDEMO (   1<<0) // do not put in mvd demo
#define STUFFCMD_DEMOONLY     (   1<<1) // put in mvd demo only
void trap_stuffcmd(intptr_t edn, const char *fmt, intptr_t flags);
void trap_localcmd(const char *fmt);
void trap_executecmd(void);
void trap_readcmd(const char *str, char *buf, intptr_t size);
void trap_redirectcmd(gedict_t *ent, char *str);

float trap_cvar(const char *var);
void trap_cvar_string(const char *var, char *buffer, intptr_t bufsize);
void trap_cvar_set(const char *var, const char *val);
void trap_cvar_set_float(const char *var, float val);
int trap_droptofloor(intptr_t edn);
int trap_walkmove(intptr_t edn, float yaw, float dist);
void trap_lightstyle(intptr_t style, char *val);
int trap_checkbottom(intptr_t edn);
int trap_pointcontents(float origin_x, float origin_y, float origin_z);
int trap_nextent(intptr_t n);
gedict_t* trap_nextclient(gedict_t *ent);
//intptr_t 	trap_find( intptr_t n,intptr_t fofs, char*str );
gedict_t* trap_find(gedict_t *ent, intptr_t fofs, char *str);
gedict_t* trap_findradius(gedict_t *ent, float *org, float rad);

void trap_makestatic(intptr_t edn);
void trap_setspawnparam(intptr_t edn);
void trap_changelevel(const char *name, const char *entityname);
void trap_multicast(float origin_x, float origin_y, float origin_z, intptr_t to);
// Request a PHS rail effect; requires the optional "railtrail" extension.
void trap_railtrail(float start_x, float start_y, float start_z, float end_x, float end_y,
					float end_z, intptr_t player, intptr_t color);
void trap_logfrag(intptr_t killer, intptr_t killee);
void trap_infokey(intptr_t edn, char *key, char *valbuff, intptr_t sizebuff);
void trap_WriteByte(intptr_t to, intptr_t data);
void trap_WriteChar(intptr_t to, intptr_t data);
void trap_WriteShort(intptr_t to, intptr_t data);
void trap_WriteLong(intptr_t to, intptr_t data);
void trap_WriteAngle(intptr_t to, float data);
void trap_WriteCoord(intptr_t to, float data);
void trap_WriteString(intptr_t to, char *data);
void trap_WriteEntity(intptr_t to, intptr_t edn);
void trap_FlushSignon(void);
void trap_disableupdates(intptr_t edn, float time);
int trap_CmdArgc(void);
void trap_CmdArgv(intptr_t arg, char *valbuff, intptr_t sizebuff);
void trap_CmdArgs(char *valbuff, intptr_t sizebuff);
void trap_CmdTokenize(char *str);
void trap_TraceCapsule(float v1_x, float v1_y, float v1_z, float v2_x, float v2_y, float v2_z,
						intptr_t nomonst, intptr_t edn, float min_x, float min_y, float min_z,
						float max_x, float max_y, float max_z);

// Native file lengths and positions can exceed INT_MAX. Seek returns a status.
intptr_t trap_FS_OpenFile(char *name, fileHandle_t *handle, fsMode_t fmode);
void trap_FS_CloseFile(fileHandle_t handle);
int trap_FS_ReadFile(char *dest, intptr_t quantity, fileHandle_t handle);
int trap_FS_WriteFile(char *src, intptr_t quantity, fileHandle_t handle);
int trap_FS_SeekFile(fileHandle_t handle, intptr_t offset, intptr_t type);
intptr_t trap_FS_TellFile(fileHandle_t handle);

#define FILELIST_GAMEDIR_ONLY	(1<<0) // if set then search in gamedir only
#define FILELIST_WITH_PATH		(1<<1) // include path to file
#define FILELIST_WITH_EXT		(1<<2) // include extension of file

int trap_FS_GetFileList(const char *path, const char *extension, char *listbuf,
								intptr_t bufsize, intptr_t flags);

// Returns the mapped slot, -1 if unavailable or -2 for an invalid slot.
int trap_Map_Extension(const char *ext_name, intptr_t mapto);

int trap_AddBot(const char *name, intptr_t bottomcolor, intptr_t topcolor, const char *skin);
void trap_RemoveBot(intptr_t edn);
int trap_SetBotUserInfo(intptr_t edn, const char *varname, const char *value, intptr_t flags);
void trap_SetBotCMD(intptr_t edn, intptr_t msec, float angles_x, float angles_y, float angles_z,
						intptr_t forwardmove, intptr_t sidemove, intptr_t upmove, intptr_t buttons,
						intptr_t impulse);

void trap_setpause(intptr_t pause);

intptr_t QVMstrftime(char *valbuff, intptr_t sizebuff, const char *fmt, intptr_t offset);

void trap_makevectors(float *v);

#define SETUSERINFO_STAR          (1<<0) // allow set star keys

int trap_SetUserInfo(intptr_t edn, const char *varname, const char *value, intptr_t flags);

int trap_movetogoal(float dist);

void trap_VisibleTo(intptr_t viewer, intptr_t first, intptr_t len, byte *visible);

// Raw calls, use _i and _f helpers instead.
void trap_SetExtField(gedict_t *ed, const char *fieldname, intptr_t val);
int trap_GetExtField(gedict_t *ed, const char *fieldname);

// Keep the full field reference. Set and Get return 1 on success and 0 on failure.
intptr_t trap_MapExtFieldPtr(const char *fieldname);
int trap_SetExtFieldPtr(gedict_t *ed, intptr_t fieldref, intptr_t *data, intptr_t size);
int trap_GetExtFieldPtr(gedict_t *ed, intptr_t fieldref, intptr_t *data, intptr_t size);
void trap_SetSendNeeded(intptr_t subject, intptr_t flags, intptr_t to);
void trap_SkipEntityPhysics(intptr_t edn);
// Moves the entity by the command in the input_* globals, see trap_MapGlobal().
void trap_runstandardplayerphysics(intptr_t edn);
// Whether the server calls GAME_CLIENT_RUNCOMMAND on this map; off as a map starts.
void trap_EnableRunClientCommand(int on);
// Has the server keep its global of that name at address; F_FLOAT or F_VECTOR.
// Returns 1 when mapped, 0 when the server has no such global and -1 when it refuses.
int trap_MapGlobal(const char *name, fieldtype_t type, void *address);

// Checks for server support before call
void ExtFieldSetAlpha(gedict_t *ed, float alpha);
float ExtFieldGetAlpha(gedict_t *ed);
void ExtFieldSetColorMod(gedict_t *ed, float r, float g, float b);
void ExtFieldSetSendEntity(gedict_t *ed, func_t callback);
qbool ExtFieldCanSetSendEntity(void);
void ExtFieldSetPvsFlags(gedict_t *ed, float pvsflags);
void SetSendNeeded(gedict_t *ed, int sendflags, int unicast);

void trap_changelevelHub(const char *name, const char *entityname, const char *startspot);
int trap_URI_Query(const char *uri, int vmentry/*GAME_...*/, void *cbcontext, const char *mimetype, const char *data, size_t datasize);
int trap_particleeffectnum(const char *effectname);
void trap_trailparticles(int effecttype, int entnum, float start_x, float start_y, float start_z, float end_x, float end_y, float end_z);
void trap_pointparticles(int effecttype, float org_x, float org_y, float org_z, float vel_x, float vel_y, float vel_z, int count);
void trap_clientstat(int statidx, int stattype, int fieldoffset);
void trap_pointerstat(int statidx, int stattype, void *offset);
