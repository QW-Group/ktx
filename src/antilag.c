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
static float antilag_physics_time; // when the engine last ran its physics pass
vec3_t antilag_origin;
vec3_t antilag_retvec;
float time_corrected;

void antilag_lagmove_all_playeronly(gedict_t *e, float ms);
float Physics_PushEntity(float push_x, float push_y, float push_z, int failonstartsolid);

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

/*
 * How long the first push of a new projectile lasts.
 *
 * The engine gives a new missile 0.05 s of flight, and the catch-up does that
 * itself. The next physics pass, in this frame or a later one, moves the
 * projectile by all the time since the last pass, also by what was before the
 * shot, so that much of the push is left for the engine to do.
 */
static float antilag_newmis_time(void)
{
	float pending, maxtic;

	pending = max(0, g_globalvars.time - antilag_physics_time);

	// the engine never runs a pass longer than this
	maxtic = cvar("sv_maxtic");
	if (maxtic > 0)
	{
		pending = min(pending, maxtic);
	}

	return max(0, ANTILAG_NEWMIS_TIME - pending);
}

static int antilag_check_new_projectile_spawn_touch(gedict_t *owner, gedict_t *e, float rewind_time)
{
	vec3_t push;
	gedict_t *old_self;
	float fraction;
	float speed;
	int original_flags;

	if (newmis != e)
	{
		return false;
	}

	speed = VectorLength(e->s.v.velocity);
	VectorClear(push);
	if (speed > 1)
	{
		/*
		 * Classic newmis performs an immediate 0.05s authoritative sweep.
		 * The client has a separate 0.02s render lookahead; keep that visual.
		 */
		VectorMA(push, antilag_newmis_time(), e->s.v.velocity, push);
	}

	antilag_lagmove_all_playeronly(owner, rewind_time);
	old_self = self;
	self = e;
	original_flags = (int)self->s.v.flags;
	self->s.v.flags = ((int)self->s.v.flags) | FL_GODMODE;
	fraction = Physics_PushEntity(PASSVEC3(push), false);
	self = old_self;

	// FL_GODMODE only tells the touch function that the hit came from the
	// catch-up. Take it off again unless the projectile is gone.
	if (!e->voided)
	{
		e->s.v.flags = original_flags;
	}

	return (fraction < 1 || g_globalvars.trace_startsolid);
}

void Physics_PushEntityTrace(float push_x, float push_y, float push_z)
{
	vec3_t push;
	vec3_t end;

	push[0] = push_x;
	push[1] = push_y;
	push[2] = push_z;

	VectorAdd(self->s.v.origin, push, end);

	traceline(PASSVEC3(self->s.v.origin), PASSVEC3(end), false, self);
}

float Physics_PushEntity(float push_x, float push_y, float push_z, int failonstartsolid) // SV_PushEntity
{
	vec3_t push;

	push[0] = push_x;
	push[1] = push_y;
	push[2] = push_z;

	Physics_PushEntityTrace(PASSVEC3(push));

	if (g_globalvars.trace_startsolid && failonstartsolid)
	{
		return g_globalvars.trace_fraction;
	}

	trap_setorigin(NUM_FOR_EDICT(self), PASSVEC3(g_globalvars.trace_endpos));

	if (g_globalvars.trace_fraction < 1 || g_globalvars.trace_startsolid)
	{
		if (self->s.v.solid >= SOLID_TRIGGER && (!((int)self->s.v.flags & FL_ONGROUND) || (self->s.v.groundentity != g_globalvars.trace_ent)))
		{
			other = PROG_TO_EDICT(g_globalvars.trace_ent);
			if (self->touch)
			{
				((void (*)(void))(self->touch))();
			}
		}
	}

	return g_globalvars.trace_fraction;
}

#define MAX_CLIP_PLANES 5
void Physics_ClipVelocity(float vel_x, float vel_y, float vel_z, float norm_x, float norm_y, float norm_z, float f) // SV_ClipVelocity
{
	vec3_t vel;
	vec3_t norm;
	vec3_t vel2;

	vel[0] = vel_x;
	vel[1] = vel_y;
	vel[2] = vel_z;

	norm[0] = norm_x;
	norm[1] = norm_y;
	norm[2] = norm_z;

	VectorScale(norm, DotProduct(vel, norm), vel2);
	VectorScale(vel2, f, vel2);
	VectorSubtract(vel, vel2, vel);

	if (vel[0] > -0.1 && vel[0] < 0.1)
	{
		vel[0] = 0;
	}
	if (vel[1] > -0.1 && vel[1] < 0.1)
	{
		vel[1] = 0;
	}
	if (vel[2] > -0.1 && vel[2] < 0.1)
	{
		vel[2] = 0;
	}

	VectorCopy(vel, antilag_retvec);
}

void Physics_Bounce(float dt)
{
	float gravity_value = cvar("sv_gravity");
	float movetime;
	float bump;

	if ((int)self->s.v.flags & FL_ONGROUND)
	{
		if (self->s.v.velocity[2] >= 1.0f / 32)
		{
			self->s.v.flags = (int)self->s.v.flags & ~FL_ONGROUND;
		}
		else if (!self->s.v.groundentity)
		{
			return;
		}
	}

	if (self->gravity)
	{
		self->s.v.velocity[2] -= 0.5 * dt * self->gravity * gravity_value;
	}
	else
	{
		self->s.v.velocity[2] -= 0.5 * dt * gravity_value;
	}

	VectorMA(self->s.v.angles, dt, self->s.v.avelocity, self->s.v.angles);

	movetime = dt;

	for (bump = 0; bump < MAX_CLIP_PLANES && movetime > 0; ++bump)
	{
		vec3_t move;
		// comes to rest below 60 units a second at normal gravity, as in the engine
		float d, bouncefac = 0.5, bouncestp = 60.0f / 800;

		VectorScale(self->s.v.velocity, movetime, move);
		Physics_PushEntity(PASSVEC3(move), false);

		if (g_globalvars.trace_fraction == 1 && !g_globalvars.trace_startsolid)
		{
			break;
		}

		movetime *= 1 - ((g_globalvars.trace_fraction < 1) ? g_globalvars.trace_fraction : 1);

		if (self->gravity)
		{
			bouncestp *= self->gravity * gravity_value;
		}
		else
		{
			bouncestp *= gravity_value;
		}

		Physics_ClipVelocity(PASSVEC3(self->s.v.velocity), PASSVEC3(g_globalvars.trace_plane_normal), 1 + bouncefac);
		VectorCopy(antilag_retvec, self->s.v.velocity);

		d = DotProduct(g_globalvars.trace_plane_normal, self->s.v.velocity);
		if (g_globalvars.trace_plane_normal[2] > 0.7 && d < bouncestp && d > -bouncestp)
		{
			self->s.v.flags = (int)self->s.v.flags | FL_ONGROUND;
			self->s.v.groundentity = g_globalvars.trace_ent;
			VectorClear(self->s.v.velocity);
			VectorClear(self->s.v.avelocity);
		}
		else
		{
			self->s.v.flags = (int)self->s.v.flags & ~FL_ONGROUND;
		}
	}

	if (!((int)self->s.v.flags & FL_ONGROUND))
	{
		if (self->gravity)
		{
			self->s.v.velocity[2] -= 0.5 * dt * self->gravity * gravity_value;
		}
		else
		{
			self->s.v.velocity[2] -= 0.5 * dt * gravity_value;
		}
	}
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

// The furthest a projectile travels in one step of its catch-up, in units.
#define ANTILAG_PROJ_STEP	8
#define ANTILAG_BOUNCE_STEP 32

// Forget everything, for a new map. The module can stay loaded between maps,
// and the lists would otherwise still name the previous map's entities.
void antilag_reset(void)
{
	memset(ANTILAG_MEMPOOL, 0, sizeof(ANTILAG_MEMPOOL));
	ANTILAG_MEMPOOL_WORLDSEEK = 0;
	antilag_list_players = NULL;
	antilag_list_world = NULL;
	antilag_nextthink_world = 0;
	antilag_physics_time = 0;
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

// Called at the start of every physics pass.
void antilag_updateworld(void)
{
	antilag_t *list;

	if (!IsAntilag1())
	{
		return;
	}

	antilag_physics_time = g_globalvars.time;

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

			if (VectorLength(diff) > 48) // too far apart to blend between: probably a teleport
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

			if (VectorLength(diff) > 48) // too far apart to blend between: probably a teleport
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

void antilag_lagmove_all_playeronly(gedict_t *e, float ms)
{
	float rewind_time = g_globalvars.time - ms;
	antilag_t *list;

	time_corrected = rewind_time;

	for (list = antilag_list_players; list != NULL; list = list->next)
	{
		if (list->owner->s.v.health <= 0)
		{
			continue;
		}

		if (list->owner == e)
		{
			continue;
		}

		antilag_lagmove(list, rewind_time);
	}
}

void antilag_lagmove_all_nohold(gedict_t *e, float ms, int plat_rewind)
{
	float rewind_time = g_globalvars.time - ms;
	int lag_platform;
	antilag_t *list;
	gedict_t *plat;
	vec3_t diff, org;

	time_corrected = rewind_time;

	for (list = antilag_list_players; list != NULL; list = list->next)
	{
		if (list->owner->s.v.health <= 0)
		{
			continue;
		}

		if (list->owner == e)
		{
			if (plat_rewind)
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
			}
			continue;
		}

		antilag_lagmove(list, rewind_time);
	}

	for (list = antilag_list_world; list != NULL; list = list->next)
	{
		antilag_lagmove(list, rewind_time);
	}
}

void antilag_unmove_specific(gedict_t *ent)
{
	if (!IsAntilag1())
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

	if (!IsAntilag1())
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

	if (!IsAntilag1())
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

// CSQC receives the compensated ping in one unsigned byte.
int antilag_projectile_cap_ms(void)
{
	return IsAntilag1() ? (int) bound(0, cvar("k_antilag_projectile_cap_ms"), 255) : 0;
}

/*
 * How far a player's projectiles are caught up, in ms, for a ping. The client
 * draws its own by what it was last told, a round trip ago, and the ping of one
 * command differs from the next one's by up to the time a command is for. So
 * ignore small changes briefly. A persistent difference must catch up, and
 * crossing the prediction threshold must take effect at once.
 */
int antilag_projectile_catchup_ms(gedict_t *owner, float ping_ms)
{
	int cap_ms = antilag_projectile_cap_ms();
	float threshold_ms = max(0, cvar("k_antilag_projectile_threshold_ms"));
	float steady_ms = g_globalvars.frametime * 1000 + 2;
	int ms;

	/*
	 * Do not subtract ANTILAG_MAX_PREDICTION here. That mvdsv-derived offset is
	 * for estimating predicted player hitbox time in hitscan rewind. Projectiles
	 * are new objects fired from client input, and CSQC renders them immediately
	 * from the same native newmis phase, so the authoritative projectile must be
	 * advanced by the full input-to-server time up to the projectile horizon.
	 */
	ms = ping_ms <= threshold_ms ? 0 : min(ping_ms, cap_ms);

	if (!ms || !owner->client_ping || ms == owner->client_ping || fabs(ms - owner->client_ping) > steady_ms)
	{
		owner->projectile_ping_until = 0;
		return ms;
	}

	if (!owner->projectile_ping_until)
	{
		owner->projectile_ping_until = g_globalvars.time + 0.25;
	}

	if (g_globalvars.time < owner->projectile_ping_until)
	{
		return owner->client_ping;
	}

	owner->projectile_ping_until = 0;
	return ms;
}

void antilag_lagmove_all_proj(gedict_t *owner, gedict_t *e)
{
	float ms, step_time, current_time;
	antilag_t *list;
	vec3_t old_org;
	gedict_t *oself;
	int cap_ms = antilag_projectile_cap_ms();

	if (!cap_ms)
	{
		return;
	}

	ms = owner->client_ping / 1000;

	// log hold stats, because we use nohold antilag moving

	for (list = antilag_list_players; list != NULL; list = list->next)
	{
		if (list->owner->s.v.health <= 0)
		{
			continue;
		}

		VectorCopy(list->owner->s.v.origin, list->held_origin);
		VectorCopy(list->owner->s.v.velocity, list->held_velocity);
	}

	for (list = antilag_list_world; list != NULL; list = list->next)
	{
		VectorCopy(list->owner->s.v.origin, list->held_origin);
		VectorCopy(list->owner->s.v.velocity, list->held_velocity);
	}

	VectorCopy(owner->s.v.origin, old_org);
	antilag_lagmove_all_nohold(owner, ms, true);
	VectorSubtract(owner->s.v.origin, old_org, old_org);
	VectorAdd(e->s.v.origin, old_org, old_org);
	trap_setorigin(NUM_FOR_EDICT(e), PASSVEC3(old_org));
	VectorCopy(e->s.v.origin, e->oldangles); // where the catch-up starts from
	if (owner->antilag_data != NULL)
	{
		trap_setorigin(NUM_FOR_EDICT(owner), PASSVEC3(owner->antilag_data->held_origin));
	}

	oself = self;

	step_time = min(cvar("sv_mintic"), ms);
	if (step_time * VectorLength(e->s.v.velocity) > ANTILAG_PROJ_STEP)
	{
		// one step must not carry it further than a player's hitbox is wide
		step_time = ANTILAG_PROJ_STEP / VectorLength(e->s.v.velocity);
	}

	current_time = g_globalvars.time - ms;
	if (antilag_check_new_projectile_spawn_touch(owner, e, g_globalvars.time - current_time))
	{
		self = oself;
		antilag_unmove_all(); // emergency antilag cleanup
		return;
	}

	// actual stepping through
	while (current_time < g_globalvars.time)
	{
		float remaining = g_globalvars.time - current_time;

		if (remaining <= 0)
		{
			break;
		}

		time_corrected = current_time;
		step_time = min(step_time, remaining);
		if (step_time <= 0)
		{
			break;
		}
		if (e->s.v.nextthink)
		{
			e->s.v.nextthink -= step_time;
		}

		antilag_lagmove_all_playeronly(owner, (g_globalvars.time - current_time));
		traceline(PASSVEC3(e->s.v.origin), e->s.v.origin[0] + e->s.v.velocity[0] * step_time,
				e->s.v.origin[1] + e->s.v.velocity[1] * step_time, e->s.v.origin[2] + e->s.v.velocity[2] * step_time,
				false, e);

		trap_setorigin(NUM_FOR_EDICT(e), PASSVEC3(g_globalvars.trace_endpos));

		if (g_globalvars.trace_fraction < 1 || g_globalvars.trace_startsolid)
		{
			other = PROG_TO_EDICT(g_globalvars.trace_ent);
			self = e;
			if (self->touch)
			{
				// tells the touch function that the hit came from the catch-up
				self->s.v.flags = ((int)self->s.v.flags) | FL_GODMODE;
				((void (*)(void))(self->touch))();

				if (!e->voided)
				{
					e->s.v.flags = ((int)e->s.v.flags) & ~FL_GODMODE;
				}
			}

			break;
		}

		current_time += step_time;
	}

	self = oself;

	// restore origins to held values
	antilag_unmove_all();
	time_corrected = g_globalvars.time;
}

void antilag_lagmove_all_proj_bounce(gedict_t *owner, gedict_t *e)
{
	float ms, step_time, current_time;
	antilag_t *list;
	vec3_t old_org;
	gedict_t *oself;
	int cap_ms = antilag_projectile_cap_ms();

	if (!cap_ms)
	{
		return;
	}

	ms = owner->client_ping / 1000;

	// log hold stats, because we use nohold antilag moving
	for (list = antilag_list_players; list != NULL; list = list->next)
	{
		if (list->owner->s.v.health <= 0)
		{
			continue;
		}

		VectorCopy(list->owner->s.v.origin, list->held_origin);
		VectorCopy(list->owner->s.v.velocity, list->held_velocity);
	}

	for (list = antilag_list_world; list != NULL; list = list->next)
	{
		VectorCopy(list->owner->s.v.origin, list->held_origin);
		VectorCopy(list->owner->s.v.velocity, list->held_velocity);
	}

	VectorCopy(owner->s.v.origin, old_org);
	antilag_lagmove_all_nohold(owner, ms, true);
	VectorSubtract(owner->s.v.origin, old_org, old_org);
	VectorAdd(e->s.v.origin, old_org, old_org);
	trap_setorigin(NUM_FOR_EDICT(e), PASSVEC3(old_org));
	VectorCopy(e->s.v.origin, e->oldangles); // where the catch-up starts from
	if (owner->antilag_data != NULL)
	{
		trap_setorigin(NUM_FOR_EDICT(owner), PASSVEC3(owner->antilag_data->held_origin));
	}

	oself = self;
	self = e;

	step_time = min(cvar("sv_mintic"), ms);
	if (step_time * VectorLength(e->s.v.velocity) > ANTILAG_BOUNCE_STEP)
	{
		// one step must not carry it further than a player's hitbox is wide
		step_time = ANTILAG_BOUNCE_STEP / VectorLength(e->s.v.velocity);
	}

	current_time = g_globalvars.time - ms;
	// Reproduce MVDSV's native newmis phase before applying any extra catch-up.
	if (newmis == e)
	{
		antilag_lagmove_all_playeronly(owner, ms);
		Physics_Bounce(antilag_newmis_time());
	}

	// actual step through
	while (current_time < g_globalvars.time)
	{
		float remaining = g_globalvars.time - current_time;

		if (remaining <= 0)
		{
			break;
		}

		// it hit a player and exploded: the entity is gone
		if (e->voided)
		{
			break;
		}

		step_time = min(step_time, remaining);
		if (step_time <= 0)
		{
			break;
		}

		antilag_lagmove_all_playeronly(owner, (g_globalvars.time - current_time));
		Physics_Bounce(step_time);
		if (self->s.v.nextthink)
		{
			self->s.v.nextthink -= step_time;
		}
		current_time += step_time;
	}

	self = oself;

	// restore origins to held values
	antilag_unmove_all();
}
