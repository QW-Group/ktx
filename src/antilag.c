//========================================================================
//
//  Copyright (C)  2020 - 2021	Samuel Piper
//
//  This code is free software; you can redistribute it and/or modify
//  it under the terms of the GNU GPL (General Public License); either
//  version 2 of the License, or (at your option) any later version.
//
//========================================================================
#include "g_local.h"

int ANTILAG_MEMPOOL_WORLDSEEK;
antilag_t ANTILAG_MEMPOOL[ANTILAG_MAXEDICTS];
antilag_t *antilag_list_players;
antilag_t *antilag_list_world;
float antilag_nextthink_world;
vec3_t antilag_origin;
float time_corrected;

/*
 * Whether the engine answers the "*antilag_rewind" info key. An engine that
 * does not would look the name up in the player's own userinfo instead, so the
 * key must not be read without asking first.
 */
static qbool antilag_engine_has_rewind(void)
{
	static int supported = -1;

	if (supported < 0)
	{
		supported = streq(ezinfokey(world, "\\*antilag_rewind"), "yes");
	}

	return supported;
}

/*
 * Whether the engine answers the "*ping_current" info key, asked for the same
 * reason as "*antilag_rewind" above.
 */
static qbool antilag_engine_has_current_ping(void)
{
	static int supported = -1;

	if (supported < 0)
	{
		supported = streq(ezinfokey(world, "\\*ping_current"), "yes");
	}

	return supported;
}

static qbool antilag_current_rewind(gedict_t *e, float *ms)
{
	char *rewind;

	if (!antilag_engine_has_rewind())
	{
		return false;
	}

	rewind = ezinfokey(e, "*antilag_rewind");
	if (strnull(rewind))
	{
		return false;
	}

	*ms = atof(rewind) / 1000;
	return true;
}

// The player's ping in milliseconds: for the last command when the engine can
// tell, otherwise its average over recent frames.
float antilag_current_ping_msec(gedict_t *e)
{
	char *ping;

	if (antilag_engine_has_current_ping())
	{
		ping = ezinfokey(e, "*ping_current");
		if (!strnull(ping))
		{
			return atof(ping);
		}
	}

	return atof(ezinfokey(e, "ping"));
}

void antilag_log(gedict_t *e, antilag_t *antilag)
{
	if (antilag == NULL)
	{
		return;
	}

	// stop extremely fast logging
	if (g_globalvars.time - antilag->rewind_time[antilag->rewind_seek] < 0.01)
	{
		return;
	}

	antilag->rewind_seek++;

	if (antilag->rewind_seek >= ANTILAG_MAXSTATES)
	{
		antilag->rewind_seek = 0;
	}

	VectorCopy(e->s.v.origin, antilag->rewind_origin[antilag->rewind_seek]);
	VectorCopy(e->s.v.velocity, antilag->rewind_velocity[antilag->rewind_seek]);
	antilag->rewind_time[antilag->rewind_seek] = g_globalvars.time;

	if ((int)e->s.v.flags & FL_ONGROUND)
	{
		antilag->rewind_platform_edict[antilag->rewind_seek] = e->s.v.groundentity;
	}
	else
	{
		antilag->rewind_platform_edict[antilag->rewind_seek] = 0;
	}
}

// Pool slots below this belong to players, indexed by edict number. The rest
// are handed out to movers in the order they register.
#define ANTILAG_WORLD_BASE 64

// Forget everything, for a new map. The module can stay loaded between maps,
// and the lists would otherwise still name the previous map's entities.
void antilag_reset(void)
{
	memset(ANTILAG_MEMPOOL, 0, sizeof(ANTILAG_MEMPOOL));
	ANTILAG_MEMPOOL_WORLDSEEK = 0;
	antilag_list_players = NULL;
	antilag_list_world = NULL;
	antilag_nextthink_world = 0;
}

static void antilag_unlink(antilag_t **list, antilag_t *data)
{
	if (data->prev != NULL)
	{
		data->prev->next = data->next;
	}
	else if (*list == data)
	{
		*list = data->next;
	}

	if (data->next != NULL)
	{
		data->next->prev = data->prev;
	}

	data->prev = NULL;
	data->next = NULL;
}

static void antilag_link(antilag_t **list, antilag_t *data)
{
	if (*list != NULL)
	{
		data->next = *list;
		(*list)->prev = data;
	}

	*list = data;
}

antilag_t *antilag_create_player(gedict_t *e)
{
	antilag_t *new_datastruct = &ANTILAG_MEMPOOL[NUM_FOR_EDICT(e)];

	// A slot that is still linked would take the rest of the list with it.
	antilag_delete_player(e);

	memset(new_datastruct, 0, sizeof(antilag_t));
	new_datastruct->owner = e;
	antilag_link(&antilag_list_players, new_datastruct);

	return new_datastruct;
}

void antilag_delete_player(gedict_t *e)
{
	if (e->antilag_data == NULL)
	{
		return;
	}

	antilag_unlink(&antilag_list_players, e->antilag_data);
	e->antilag_data = NULL;
}

// Returns NULL when the pool is full; the mover is then never rewound.
antilag_t *antilag_create_world(gedict_t *e)
{
	antilag_t *new_datastruct;

	if (ANTILAG_WORLD_BASE + ANTILAG_MEMPOOL_WORLDSEEK >= ANTILAG_MAXEDICTS)
	{
		return NULL;
	}

	new_datastruct = &ANTILAG_MEMPOOL[ANTILAG_WORLD_BASE + ANTILAG_MEMPOOL_WORLDSEEK];
	ANTILAG_MEMPOOL_WORLDSEEK++;

	memset(new_datastruct, 0, sizeof(antilag_t));
	new_datastruct->owner = e;
	antilag_link(&antilag_list_world, new_datastruct);

	return new_datastruct;
}

// The slot is not handed out again before the next map.
void antilag_delete_world(gedict_t *e)
{
	if (e->antilag_data == NULL)
	{
		return;
	}

	antilag_unlink(&antilag_list_world, e->antilag_data);
	e->antilag_data = NULL;
}

void antilag_updateworld(void)
{
	antilag_t *list;

	if (g_globalvars.time < antilag_nextthink_world)
	{
		return;
	}

	antilag_nextthink_world = g_globalvars.time + cvar("sv_mintic");

	for (list = antilag_list_world; list != NULL; list = list->next)
	{
		antilag_log(list->owner, list);
	}
}

/*
 * Move an entity to where it was at goal_time.
 *
 * The caller must have stored the entity's present origin and velocity in
 * held_origin and held_velocity. Where the goal lies past the newest logged
 * position, the answer is worked out from the present, and the entity's own
 * origin is no use for that: the projectile catch-up rewinds the same entity
 * once per step, so it has usually been moved already.
 */
void antilag_lagmove(antilag_t *data, float goal_time)
{
	float seek_time, under_time, over_time, frac;
	int seek, old_seek, no_xerp = true;
	gedict_t *owner = data->owner;
	vec3_t lerp_origin, diff;

	// don't rewind past spawns
	goal_time = max(goal_time, data->owner->spawn_time);

	if (data->owner->client_lastupdated > 0)
	{
		if (goal_time > data->owner->client_lastupdated)
		{
			no_xerp = false;
		}
	}

	if (no_xerp) // this should be true unless client is stuttering a lot
	{
		old_seek = data->rewind_seek;
		seek = data->rewind_seek - 1;

		if (seek < 0)
		{
			seek = ANTILAG_MAXSTATES - 1;
		}

		seek_time = data->rewind_time[seek];
		while (seek != data->rewind_seek && seek_time > goal_time)
		{
			old_seek = seek;
			seek--;
			if (seek < 0)
			{
				seek = ANTILAG_MAXSTATES - 1;
			}
			seek_time = data->rewind_time[seek];
		}

		under_time = data->rewind_time[old_seek];
		over_time = data->rewind_time[seek];
		// 2 sends an entity with nothing logged around the goal to the branch
		// that works from the present
		frac = (under_time > over_time) ? ((goal_time - over_time) / (under_time - over_time)) : 2;

		if (frac <= 1)
		{
			VectorSubtract(data->rewind_origin[old_seek], data->rewind_origin[seek], diff);

			if (VectorLength(diff) > 48) // whoops, maybe we teleported?
			{
				frac = 1;
			}

			VectorScale(diff, frac, diff);
			VectorAdd(data->rewind_origin[seek], diff, lerp_origin);
		}
		else
		{
			frac = (goal_time - over_time) / (g_globalvars.time - over_time);
			frac = min(frac, 1);

			VectorSubtract(data->held_origin, data->rewind_origin[data->rewind_seek], diff);

			if (VectorLength(diff) > 48) // whoops, maybe we teleported?
			{
				frac = 1;
			}

			VectorScale(diff, frac, diff);
			VectorAdd(data->rewind_origin[data->rewind_seek], diff, lerp_origin);
			seek = data->rewind_seek;
		}
	}
	else // we need to extrapolate to make up for bad connection
	{
		VectorMA(data->held_origin, min(goal_time - data->owner->client_lastupdated, ANTILAG_MAX_XERP), data->held_velocity, lerp_origin);
	}

	trap_setorigin(NUM_FOR_EDICT(owner), PASSVEC3(lerp_origin));
}

void antilag_getorigin(antilag_t *data, float goal_time)
{
	int old_seek = data->rewind_seek;
	int seek = data->rewind_seek - 1;
	float seek_time, under_time, over_time, frac;
	gedict_t *owner;
	vec3_t lerp_origin, diff;

	if (seek < 0)
	{
		seek = ANTILAG_MAXSTATES - 1;
	}

	seek_time = data->rewind_time[seek];
	while (seek != data->rewind_seek && seek_time > goal_time)
	{
		old_seek = seek;
		seek--;
		if (seek < 0)
		{
			seek = ANTILAG_MAXSTATES - 1;
		}
		seek_time = data->rewind_time[seek];
	}

	under_time = data->rewind_time[old_seek];
	over_time = data->rewind_time[seek];
	frac = (under_time > over_time) ? ((goal_time - over_time) / (under_time - over_time)) : 2;
	owner = data->owner;

	if (frac <= 1)
	{
		VectorSubtract(data->rewind_origin[old_seek], data->rewind_origin[seek], diff);
		VectorScale(diff, frac, diff);
		VectorAdd(data->rewind_origin[seek], diff, lerp_origin);
	}
	else
	{
		frac = (goal_time - over_time) / (g_globalvars.time - over_time);
		VectorSubtract(owner->s.v.origin, data->rewind_origin[data->rewind_seek], diff);
		VectorScale(diff, frac, diff);
		VectorAdd(data->rewind_origin[data->rewind_seek], diff, lerp_origin);
		seek = data->rewind_seek;
	}

	VectorCopy(lerp_origin, antilag_origin);
}

int antilag_getseek(antilag_t *data, float ms)
{
	float seek_time, goal_time = g_globalvars.time - ms;
	int seek = data->rewind_seek - 1;

	if (seek < 0)
	{
		seek = ANTILAG_MAXSTATES - 1;
	}

	seek_time = data->rewind_time[seek];
	while (seek != data->rewind_seek && seek_time > goal_time)
	{
		seek--;
		if (seek < 0)
		{
			seek = ANTILAG_MAXSTATES - 1;
		}
		seek_time = data->rewind_time[seek];
	}

	return seek;
}

void antilag_lagmove_all(gedict_t *e, float ms)
{
	float rewind_time = g_globalvars.time - ms;
	int lag_platform;
	gedict_t *plat;
	antilag_t *list;
	vec3_t diff, org;

	time_corrected = rewind_time;

	for (list = antilag_list_players; list != NULL; list = list->next)
	{
		if (list->owner->s.v.health <= 0)
		{
			continue;
		}

		VectorCopy(list->owner->s.v.origin, list->held_origin);
		VectorCopy(list->owner->s.v.velocity, list->held_velocity);

		if (list->owner == e)
		{
			lag_platform = list->rewind_platform_edict[antilag_getseek(list, ms)];
			if (lag_platform)
			{
				plat = PROG_TO_EDICT(lag_platform);
				if (plat->antilag_data != NULL)
				{
					VectorClear(diff);
					antilag_getorigin(plat->antilag_data, rewind_time);
					VectorSubtract(antilag_origin, plat->s.v.origin, diff);

					VectorAdd(e->s.v.origin, diff, org);

					trap_setorigin(NUM_FOR_EDICT(e), PASSVEC3(org));
				}
			}
			continue;
		}

		antilag_lagmove(list, rewind_time);
	}

	for (list = antilag_list_world; list != NULL; list = list->next)
	{
		VectorCopy(list->owner->s.v.origin, list->held_origin);
		VectorCopy(list->owner->s.v.velocity, list->held_velocity);
		antilag_lagmove(list, rewind_time);
	}
}

void antilag_unmove_specific(gedict_t *ent)
{
	if (cvar("sv_antilag") != 1)
	{
		return;
	}

	if (time_corrected >= g_globalvars.time)
	{
		return;
	}

	trap_setorigin(NUM_FOR_EDICT(ent), PASSVEC3(ent->antilag_data->held_origin));
}

void antilag_unmove_all(void)
{
	antilag_t *list;

	if (cvar("sv_antilag") != 1)
	{
		return;
	}

	time_corrected = g_globalvars.time;

	for (list = antilag_list_players; list != NULL; list = list->next)
	{
		if (list->owner->s.v.health <= 0)
		{
			continue;
		}

		trap_setorigin(NUM_FOR_EDICT(list->owner), PASSVEC3(list->held_origin));
	}

	for (list = antilag_list_world; list != NULL; list = list->next)
	{
		trap_setorigin(NUM_FOR_EDICT(list->owner), PASSVEC3(list->held_origin));
	}
}

void antilag_lagmove_all_hitscan(gedict_t *e)
{
	float ms;

	if (cvar("sv_antilag") != 1)
	{
		return;
	}

	if (!antilag_current_rewind(e, &ms))
	{
		ms = antilag_current_ping_msec(e) / 1000;
		ms -= (ms < ANTILAG_MAX_PREDICTION ? (1 / 77.0) : ANTILAG_MAX_PREDICTION);
	}

	if (ms > ANTILAG_REWIND_MAXHITSCAN)
	{
		ms = ANTILAG_REWIND_MAXHITSCAN;
	}
	else if (ms < 0)
	{
		ms = 0;
	}

	antilag_lagmove_all(e, ms);
}
