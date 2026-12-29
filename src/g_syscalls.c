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

//#include "g_local.h"
// this file is only included when building a dll
// g_syscalls.asm is included instead when building a qvm
#ifdef Q3_VM
#error "Do not use in VM build"
#endif

#include "g_local.h"

static intptr_t ( QDECL *syscall)(intptr_t arg, ...) =
( intptr_t ( QDECL * ) ( intptr_t, ... ) ) -1;

void VISIBILITY_VISIBLE dllEntry(intptr_t ( QDECL *syscallptr)(intptr_t arg, ...))
{
	syscall = syscallptr;
}

typedef union fi_s
{
	float _float;
	intptr_t _int;
} fi_t;

static intptr_t PASSFLOAT(float x)
{
	fi_t rc;

	rc._float = x;

	return rc._int;
}

int trap_GetApiVersion(void)
{
	return (int)syscall(G_GETAPIVERSION);
}

qbool trap_GetEntityToken(char *token, intptr_t size)
{
	return (qbool)syscall(G_GetEntityToken, (intptr_t) token, size);
}

void trap_DPrintf(const char *fmt)
{
	syscall(G_DPRINT, (intptr_t) fmt);
}

void trap_conprint(const char *fmt)
{
	syscall(G_conprint, (intptr_t) fmt);
}

void trap_BPrint(intptr_t level, const char *fmt, intptr_t flags)
{
	syscall(G_BPRINT, level, (intptr_t) fmt, flags);
}

void trap_SPrint(intptr_t edn, intptr_t level, const char *fmt, intptr_t flags)
{
	syscall(G_SPRINT, edn, level, (intptr_t) fmt, flags);
}

void trap_CenterPrint(intptr_t edn, const char *fmt)
{
	syscall(G_CENTERPRINT, edn, (intptr_t) fmt);
}

void trap_Error(const char *fmt)
{
	syscall(G_ERROR, (intptr_t) fmt);
}

int trap_spawn(void)
{
	return (int)syscall(G_SPAWN_ENT);
}

void trap_remove(intptr_t edn)
{
	syscall(G_REMOVE_ENT, edn);
}

void trap_precache_sound(char *name)
{
	syscall(G_PRECACHE_SOUND, (intptr_t) name);
}
void trap_precache_model(char *name)
{
	syscall(G_PRECACHE_MODEL, (intptr_t) name);
}
int trap_precache_vwep_model(char *name)
{
	return (int)syscall(G_PRECACHE_VWEP_MODEL, (intptr_t) name);
}

void trap_setorigin(intptr_t edn, float origin_x, float origin_y, float origin_z)
{
	syscall(G_SETORIGIN, edn, PASSFLOAT(origin_x), PASSFLOAT(origin_y), PASSFLOAT(origin_z));
}

void trap_setsize(intptr_t edn, float min_x, float min_y, float min_z, float max_x, float max_y,
					float max_z)
{
	syscall(G_SETSIZE, edn, PASSFLOAT(min_x), PASSFLOAT(min_y), PASSFLOAT(min_z), PASSFLOAT(max_x),
			PASSFLOAT(max_y), PASSFLOAT(max_z));
}

void trap_setmodel(intptr_t edn, char *model)
{
	syscall(G_SETMODEL, edn, (intptr_t) model);
}

void trap_ambientsound(float pos_x, float pos_y, float pos_z, char *samp, float vol, float atten)
{
	syscall(G_AMBIENTSOUND, PASSFLOAT(pos_x), PASSFLOAT(pos_y), PASSFLOAT(pos_z), (intptr_t) samp,
			PASSFLOAT(vol), PASSFLOAT(atten));
}

void trap_sound(intptr_t edn, intptr_t channel, char *samp, float vol, float att)
{
	syscall(G_SOUND, edn, channel, (intptr_t) samp, PASSFLOAT(vol), PASSFLOAT(att));
}

int trap_checkclient(void)
{
	return (int)syscall(G_CHECKCLIENT);
}

void trap_traceline(float v1_x, float v1_y, float v1_z, float v2_x, float v2_y, float v2_z,
					intptr_t nomonst, intptr_t edn)
{
	syscall(G_TRACELINE, PASSFLOAT(v1_x), PASSFLOAT(v1_y), PASSFLOAT(v1_z), PASSFLOAT(v2_x),
			PASSFLOAT(v2_y), PASSFLOAT(v2_z), nomonst, edn);
}

void trap_stuffcmd(intptr_t edn, const char *fmt, intptr_t flags)
{
	syscall(G_STUFFCMD, edn, (intptr_t) fmt, flags);
}

void trap_localcmd(const char *fmt)
{
	syscall(G_LOCALCMD, (intptr_t) fmt);
}

void trap_executecmd(void)
{
	syscall(G_executecmd);
}

void trap_readcmd(const char *str, char *buf, intptr_t size)
{
	syscall(G_readcmd, (intptr_t) str, (intptr_t) buf, size);
}

void trap_redirectcmd(gedict_t *ent, char *str)
{
	syscall(G_redirectcmd, (intptr_t) ent, (intptr_t) str);
}

float trap_cvar(const char *var)
{
	fi_t tmp;

	tmp._int = syscall(G_CVAR, (intptr_t) var);

	return tmp._float;
}

void trap_cvar_string(const char *var, char *buffer, intptr_t buffsize)
{
	syscall(G_CVAR_STRING, (intptr_t) var, (intptr_t) buffer, buffsize);
}

void trap_cvar_set(const char *var, const char *val)
{
	syscall(G_CVAR_SET, (intptr_t) var, (intptr_t) val);
}

void trap_cvar_set_float(const char *var, float val)
{
	syscall(G_CVAR_SET_FLOAT, (intptr_t) var, PASSFLOAT(val));
}

int trap_droptofloor(intptr_t edn)
{
	return (int)syscall(G_DROPTOFLOOR, edn);
}

int trap_walkmove(intptr_t edn, float yaw, float dist)
{
	return (int)syscall(G_WALKMOVE, edn, PASSFLOAT(yaw), PASSFLOAT(dist));
}

int trap_movetogoal(float dist)
{
	return (int)syscall(G_MOVETOGOAL, PASSFLOAT(dist));
}

void trap_lightstyle(intptr_t style, char *val)
{
	syscall(G_LIGHTSTYLE, style, (intptr_t) val);
}

int trap_checkbottom(intptr_t edn)
{
	return (int)syscall(G_CHECKBOTTOM, edn);
}

int trap_pointcontents(float origin_x, float origin_y, float origin_z)
{
	return (int)syscall(G_POINTCONTENTS, PASSFLOAT(origin_x), PASSFLOAT(origin_y), PASSFLOAT(origin_z));
}

int trap_nextent(intptr_t n)
{
	return (int)syscall(G_NEXTENT, n);
}

gedict_t* trap_nextclient(gedict_t *ent)
{
	return (gedict_t*) syscall(G_NEXTCLIENT, (intptr_t) ent);
}

/*intptr_t trap_find( intptr_t n,intptr_t fofs, char*str )
 {
 return syscall( G_Find, n, fofs, (intptr_t)str );
 }*/
gedict_t* trap_find(gedict_t *ent, intptr_t fofs, char *str)
{
	return (gedict_t*) syscall(G_Find, (intptr_t) ent, fofs, (intptr_t) str);
}

gedict_t* trap_findradius(gedict_t *ent, float *org, float rad)
{
	return (gedict_t*) syscall(G_FINDRADIUS, (intptr_t) ent, (intptr_t) org, PASSFLOAT(rad));
}

void trap_makestatic(intptr_t edn)
{
	syscall(G_MAKESTATIC, edn);
}

void trap_setspawnparam(intptr_t edn)
{
	syscall(G_SETSPAWNPARAMS, edn);
}

void trap_changelevel(const char *name, const char *entityname)
{
	syscall(G_CHANGELEVEL, name, entityname);
}

void trap_multicast(float origin_x, float origin_y, float origin_z, intptr_t to)
{
	syscall(G_MULTICAST, PASSFLOAT(origin_x), PASSFLOAT(origin_y), PASSFLOAT(origin_z), to);
}

// Let the server select the wire format for clients and recordings.
void trap_railtrail(float start_x, float start_y, float start_z, float end_x, float end_y,
					float end_z, intptr_t player, intptr_t color)
{
	syscall(G_RAILTRAIL, PASSFLOAT(start_x), PASSFLOAT(start_y), PASSFLOAT(start_z),
			PASSFLOAT(end_x), PASSFLOAT(end_y), PASSFLOAT(end_z), player, color);
}

void trap_logfrag(intptr_t killer, intptr_t killee)
{
	syscall(G_LOGFRAG, killer, killee);
}

void trap_infokey(intptr_t edn, char *key, char *valbuff, intptr_t sizebuff)
{
	syscall(G_GETINFOKEY, edn, (intptr_t) key, (intptr_t) valbuff, sizebuff);
}

void trap_WriteByte(intptr_t to, intptr_t data)
{
	syscall(G_WRITEBYTE, to, data);
}

void trap_WriteChar(intptr_t to, intptr_t data)
{
	syscall(G_WRITECHAR, to, data);
}

void trap_WriteShort(intptr_t to, intptr_t data)
{
	syscall(G_WRITESHORT, to, data);
}

void trap_WriteLong(intptr_t to, intptr_t data)
{
	syscall(G_WRITELONG, to, data);
}

void trap_WriteAngle(intptr_t to, float data)
{
	syscall(G_WRITEANGLE, to, PASSFLOAT(data));
}

void trap_WriteCoord(intptr_t to, float data)
{
	syscall(G_WRITECOORD, to, PASSFLOAT(data));
}

void trap_WriteString(intptr_t to, char *data)
{
	syscall(G_WRITESTRING, to, (intptr_t) data);
}

void trap_WriteEntity(intptr_t to, intptr_t edn)
{
	syscall(G_WRITEENTITY, to, edn);
}

void trap_FlushSignon(void)
{
	syscall(G_FLUSHSIGNON);
}

void trap_disableupdates(intptr_t edn, float time)
{
	syscall(G_DISABLEUPDATES, edn, PASSFLOAT(time));
}

int trap_CmdArgc(void)
{
	return (int)syscall(G_CMD_ARGC);
}
void trap_CmdArgv(intptr_t arg, char *valbuff, intptr_t sizebuff)
{
	syscall(G_CMD_ARGV, arg, (intptr_t) valbuff, sizebuff);
}

void trap_CmdArgs(char *valbuff, intptr_t sizebuff)
{
	syscall(G_CMD_ARGS, (intptr_t) valbuff, sizebuff);
}

void trap_CmdTokenize(char *str)
{
	syscall(G_CMD_TOKENIZE, (intptr_t) str);
}

void trap_TraceCapsule(float v1_x, float v1_y, float v1_z, float v2_x, float v2_y, float v2_z,
						intptr_t nomonst, intptr_t edn, float min_x, float min_y, float min_z,
						float max_x, float max_y, float max_z)
{
	syscall(G_TraceCapsule, PASSFLOAT(v1_x), PASSFLOAT(v1_y), PASSFLOAT(v1_z), PASSFLOAT(v2_x),
			PASSFLOAT(v2_y), PASSFLOAT(v2_z), nomonst, edn, PASSFLOAT(min_x), PASSFLOAT(min_y),
			PASSFLOAT(min_z), PASSFLOAT(max_x), PASSFLOAT(max_y), PASSFLOAT(max_z));
}

intptr_t trap_FS_OpenFile(char *name, fileHandle_t *handle, fsMode_t fmode)
{
	return syscall(G_FSOpenFile, (intptr_t) name, (intptr_t) handle, fmode);
}

void trap_FS_CloseFile(fileHandle_t handle)
{
	syscall(G_FSCloseFile, handle);
}

int trap_FS_ReadFile(char *dest, intptr_t quantity, fileHandle_t handle)
{
	return (int)syscall(G_FSReadFile, (intptr_t) dest, quantity, handle);
}

int trap_FS_WriteFile(char *src, intptr_t quantity, fileHandle_t handle)
{
	return (int)syscall(G_FSWriteFile, (intptr_t) src, quantity, handle);
}

int trap_FS_SeekFile(fileHandle_t handle, intptr_t offset, intptr_t type)
{
	return (int)syscall(G_FSSeekFile, handle, offset, type);
}

intptr_t trap_FS_TellFile(fileHandle_t handle)
{
	return syscall(G_FSTellFile, (intptr_t) handle);
}

int trap_FS_GetFileList(const char *path, const char *extension, char *listbuf,
								intptr_t bufsize, intptr_t flags)
{
	return (int)syscall(G_FSGetFileList, (intptr_t) path, (intptr_t) extension, (intptr_t) listbuf,
					bufsize, flags);
}

int trap_Map_Extension(const char *ext_name, intptr_t mapto)
{
	return (int)syscall(G_Map_Extension, (intptr_t) ext_name, mapto);
}

int trap_AddBot(const char *name, intptr_t bottomcolor, intptr_t topcolor, const char *skin)
{
	return (int)syscall(G_Add_Bot, (intptr_t) name, bottomcolor, topcolor, (intptr_t) skin);
}

void trap_RemoveBot(intptr_t edn)
{
	syscall(G_Remove_Bot, edn);
}

int trap_SetBotUserInfo(intptr_t edn, const char *varname, const char *value, intptr_t flags)
{
	return (int)syscall(G_SetBotUserInfo, edn, (intptr_t) varname, (intptr_t) value, flags);
}

void trap_SetBotCMD(intptr_t edn, intptr_t msec, float angles_x, float angles_y, float angles_z,
						intptr_t forwardmove, intptr_t sidemove, intptr_t upmove, intptr_t buttons,
						intptr_t impulse)
{
	syscall(G_SetBotCMD, edn, msec, PASSFLOAT(angles_x), PASSFLOAT(angles_y),
					PASSFLOAT(angles_z), forwardmove, sidemove, upmove, buttons, impulse);
}

void trap_setpause(intptr_t pause)
{
	syscall(G_SETPAUSE, pause);
}

intptr_t QVMstrftime(char *valbuff, intptr_t sizebuff, const char *fmt, intptr_t offset)
{
	return syscall(G_QVMstrftime, (intptr_t) valbuff, sizebuff, (intptr_t) fmt, offset);
}

void trap_makevectors(float *v)
{
	syscall(G_MAKEVECTORS, (intptr_t) v);
}

#if defined( __linux__ ) || defined( _WIN32 ) /* || defined( __APPLE__ ) require?*/
size_t strlcpy(char *dst, const char *src, size_t siz)
{
	return syscall(g_strlcpy, (intptr_t) dst, (intptr_t) src, (intptr_t) siz);
}

size_t strlcat(char *dst, const char *src, size_t siz)
{
	return syscall(g_strlcat, (intptr_t) dst, (intptr_t) src, (intptr_t) siz);
}
#endif

int trap_SetUserInfo(intptr_t edn, const char *varname, const char *value, intptr_t flags)
{
	return (int)syscall(G_SETUSERINFO, edn, (intptr_t) varname, (intptr_t) value, flags);
}

void trap_VisibleTo(intptr_t viewer, intptr_t first, intptr_t len, byte *visible)
{
	syscall(G_VISIBLETO, viewer, first, len, (intptr_t) visible);
}

intptr_t trap_MapExtFieldPtr(const char *fieldname)
{
	return syscall(G_MAPEXTFIELDPTR, (intptr_t)fieldname);
}

int trap_SetExtFieldPtr(gedict_t *ed, intptr_t fieldref, intptr_t *data, intptr_t size)
{
	return (int)syscall(G_SETEXTFIELDPTR, (intptr_t)ed, fieldref, (intptr_t)data, size);
}

int trap_GetExtFieldPtr(gedict_t *ed, intptr_t fieldref, intptr_t *data, intptr_t size)
{
	return (int)syscall(G_GETEXTFIELDPTR, (intptr_t)ed, fieldref, (intptr_t)data, size);
}

void trap_SetExtField(gedict_t *ed, const char *fieldname, intptr_t val)
{
	syscall(G_SETEXTFIELD, (intptr_t)ed, (intptr_t)fieldname, val);
}

int trap_GetExtField(gedict_t *ed, const char *fieldname)
{
	return (int)syscall(G_GETEXTFIELD, (intptr_t)ed, (intptr_t)fieldname);
}

void trap_changelevelHub(const char *name, const char *entityname, const char *startspot)
{
	syscall(G_CHANGELEVEL_HUB, name, entityname, startspot);
}

int trap_URI_Query(const char *uri, int vmentry/*GAME_...*/, void *cbcontext, const char *mimetype, const char *data, size_t datasize)
{
	return (int)syscall(G_URI_QUERY, (intptr_t)uri, vmentry, (intptr_t)cbcontext, (intptr_t)mimetype, (intptr_t)data, (intptr_t)datasize);
}

int trap_particleeffectnum(const char *effectname)
{
	return (int)syscall(G_PARTICLEEFFECTNUM, (intptr_t)effectname);
}

void trap_trailparticles(int effecttype, int entnum, float start_x, float start_y, float start_z, float end_x, float end_y, float end_z)
{
	syscall(G_TRAILPARTICLES, (intptr_t)effecttype, entnum,
				PASSFLOAT(start_x),	PASSFLOAT(start_y),	PASSFLOAT(start_z),
				PASSFLOAT(end_x),	PASSFLOAT(end_y),	PASSFLOAT(end_z));
}

void trap_pointparticles(int effecttype, float org_x, float org_y, float org_z, float vel_x, float vel_y, float vel_z, int count)
{
	syscall(G_POINTPARTICLES, (intptr_t)effecttype,
				PASSFLOAT(org_x),	PASSFLOAT(org_y),	PASSFLOAT(org_z),
				PASSFLOAT(vel_x),	PASSFLOAT(vel_y),	PASSFLOAT(vel_z), count);
}

void trap_clientstat(int statidx, int stattype, int fieldoffset)
{
	syscall(G_CLIENTSTAT, statidx, stattype, fieldoffset);
}

void trap_pointerstat(int statidx, int stattype, void *offset)
{
	syscall(G_POINTERSTAT, statidx, stattype, (intptr_t)offset);
}

void trap_SetSendNeeded(intptr_t subject, intptr_t flags, intptr_t to)
{
	syscall(G_SETSENDNEEDED, subject, flags, to);
}

void trap_SkipEntityPhysics(intptr_t edn)
{
	syscall(G_SKIPENTITYPHYSICS, edn);
}

void trap_runstandardplayerphysics(intptr_t edn)
{
	syscall(G_RUNSTANDARDPLAYERPHYSICS, edn);
}

void trap_EnableRunClientCommand(int on)
{
	syscall(G_ENABLERUNCLIENTCOMMAND, (intptr_t)on);
}

int trap_MapGlobal(const char *name, fieldtype_t type, void *address)
{
	return (int)syscall(G_MAPGLOBAL, (intptr_t)name, (intptr_t)type, (intptr_t)address);
}
