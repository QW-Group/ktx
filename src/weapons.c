/*
 *  QWProgs-DM
 *  Copyright (C) 2004  [sd] angel
 *
 *  This code is based on QuakeWorld DM mod code by Id Software, Inc.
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

#include "g_local.h"

void ReportMe(void);
void AdminImpBot(void);
void CaptainPickPlayer(void);
void ChasecamToggleButton(void);
void ClanArenaTrackingToggleButton(void);

// Bots support
void BotsRocketSpawned(gedict_t *newmis);
void BotsGrenadeSpawned(gedict_t *newmis);
float BotsGrenadeFuse(gedict_t *grenade);

void AmmoUsed(gedict_t *player)
{
#ifdef BOT_SUPPORT
	if (player->fb.ammo_used)
	{
		player->fb.ammo_used(player);
	}
#endif
}

// called by SP_worldspawn
void W_Precache(void)
{
	trap_precache_sound("weapons/r_exp3.wav");	// new rocket explosion
	trap_precache_sound("weapons/rocket1i.wav");	// spike gun
	trap_precache_sound("weapons/sgun1.wav");
	trap_precache_sound("weapons/guncock.wav");	// player shotgun
	trap_precache_sound("weapons/ric1.wav");	// ricochet (used in c code)
	trap_precache_sound("weapons/ric2.wav");	// ricochet (used in c code)
	trap_precache_sound("weapons/ric3.wav");	// ricochet (used in c code)
	trap_precache_sound("weapons/spike2.wav");	// super spikes
	trap_precache_sound("weapons/tink1.wav");	// spikes tink (used in c code)
	trap_precache_sound("weapons/grenade.wav");	// grenade launcher
	trap_precache_sound("weapons/bounce.wav");	// grenade bounce
	trap_precache_sound("weapons/shotgn2.wav");	// super shotgun

	if (cvar("k_instagib_custom_models"))
	{
		trap_precache_sound("weapons/coilgun.wav");	// player railgun for instagib
	}
}

void W_FireSpikes(float ox);
void W_FireLightning(void);
void GrenadeExplode(void);

/*
 * When a grenade's fuse runs out, or 0 for what has none. In dmm4's grenade mode
 * it is removed then instead, and while the bots keep an eye on it the think is
 * theirs, which comes round every 0.05 s until it puts the fuse back.
 */
static float GrenadeFuse(gedict_t *e)
{
	if (strneq(e->classname, "grenade"))
	{
		return 0;
	}

	if (e->think == (func_t) GrenadeExplode)
	{
		return e->s.v.nextthink;
	}

#ifdef BOT_SUPPORT
	return BotsGrenadeFuse(e);
#else
	return 0;
#endif
}

qbool SendEntity_Projectile(int sendflags)
{
	gedict_t *owner = PROG_TO_EDICT(self->s.v.owner);

	/*
	 * Any client running csqc runs the csprogs this server ships, so it speaks
	 * this schema. The world stands for the demo recorder, which the engine
	 * writes this way only when the server asks for it with sv_mvd_csqc. Turned
	 * away, a projectile would be in the demo neither like this nor as the
	 * ordinary entity it no longer is.
	 */
	if ((other != world) && !iKey(other, "csqcactive"))
	{
		return false;
	}

	WriteByte(MSG_CSQC, ENT_PROJECTILE);

	// A first send arrives with every bit set, also those that mean nothing here.
	sendflags &= PROJECTILE_INITIAL;

	if (streq(self->classname, "hook"))
	{
		sendflags |= PROJECTILE_HOOK;
	}
	/*
	 * The owner's client, which predicts the kick of its splash, is told when
	 * it was fired on their weapon clock, and for a grenade when its fuse runs
	 * out. That goes with the owner, which a first send carries.
	 */
	else if ((sendflags & PROJECTILE_OWNER) && (owner == other) && IsAntilag1()
			&& (streq(self->classname, "rocket") || GrenadeFuse(self)) && self->fire_clock)
	{
		sendflags |= PROJECTILE_CLOCKS;
	}

	if (self->pos1[0] == 0 && self->pos1[1] == 0 && self->pos1[2] == 0)
	{
		sendflags &= ~PROJECTILE_SPAWN_ORIGIN;
	}

	WriteByte(MSG_CSQC, sendflags);

	if (sendflags & PROJECTILE_ORIGIN)
	{
		WriteCoord(MSG_CSQC, self->s.v.origin[0]);
		WriteCoord(MSG_CSQC, self->s.v.origin[1]);
		WriteCoord(MSG_CSQC, self->s.v.origin[2]);

		if (GrappleRidesPlayer(self))
		{
			// it keeps its speed and is put back on the player every frame
			WriteCoord(MSG_CSQC, 0);
			WriteCoord(MSG_CSQC, 0);
			WriteCoord(MSG_CSQC, 0);
		}
		else
		{
			WriteCoord(MSG_CSQC, self->s.v.velocity[0]);
			WriteCoord(MSG_CSQC, self->s.v.velocity[1]);
			WriteCoord(MSG_CSQC, self->s.v.velocity[2]);
		}

		// the time that is the place of, not that of sending; see SendEntity_Mover()
		WriteFloat(MSG_CSQC, mover_frame_time);
	}

	if (sendflags & PROJECTILE_MODEL)
	{
		WriteShort(MSG_CSQC, self->s.v.modelindex);
		WriteShort(MSG_CSQC, self->s.v.effects);
	}

	if (sendflags & PROJECTILE_ANGLES)
	{
		WriteAngle(MSG_CSQC, self->s.v.angles[0]);
		WriteAngle(MSG_CSQC, self->s.v.angles[1]);
		WriteAngle(MSG_CSQC, self->s.v.angles[2]);
	}

	if (sendflags & PROJECTILE_OWNER)
	{
		WriteEntity(MSG_CSQC, PROG_TO_EDICT(self->s.v.owner)); // we only care about the owner if it's a player, otherwise world
	}

	if (sendflags & PROJECTILE_SPAWN_ORIGIN)
	{
		WriteCoord(MSG_CSQC, self->pos1[0]);
		WriteCoord(MSG_CSQC, self->pos1[1]);
		WriteCoord(MSG_CSQC, self->pos1[2]);
	}

	if (sendflags & PROJECTILE_CLOCKS)
	{
		WriteFloat(MSG_CSQC, self->fire_clock);
		// the server time it explodes at; a rocket explodes where it hits
		WriteFloat(MSG_CSQC, GrenadeFuse(self));
	}

	return true;
}

/*
 * Whether a newly fired projectile still exists. The antilag catch-up can run
 * it into something before its fire function has finished with it. Every
 * projectile sets voided when it explodes, just before it is removed, and the
 * engine does not touch that field, so it says so on any engine.
 */
static qbool ProjectileIsLive(gedict_t *projectile)
{
	return projectile && (projectile != world) && !projectile->voided;
}

/*
 * Hand a new projectile to CSQC. Only KTX's own antilag needs that: a client
 * predicts its projectiles and takes the server's one over from the prediction.
 * In the other modes projectiles stay ordinary entities.
 */
static void ScheduleProjectileSendIfLive(gedict_t *projectile)
{
	if (!antilag_projectile_cap_ms())
	{
		return;
	}

	if (!ProjectileIsLive(projectile) || !projectile->s.v.modelindex)
	{
		return;
	}

	ExtFieldSetSendEntity(projectile, (func_t)SendEntity_Projectile);
	SetSendNeeded(projectile, PROJECTILE_INITIAL, 0);
}

void UpdateProjectileSendNeeded(void)
{
	gedict_t *projectile;

	if (!IsAntilag1())
	{
		return;
	}

	for (projectile = world; (projectile = nextent(projectile));)
	{
		if (!projectile->isMissile || !projectile->s.v.modelindex || !projectile->SendEntity)
		{
			continue;
		}

		/*
		 * Grenades bounce under full server physics. The initial CSQC snapshot is
		 * not enough for clients to reproduce that path, so keep live grenades
		 * corrected with authoritative origin/velocity/time updates.
		 */
		if (streq(projectile->classname, "grenade"))
		{
			SetSendNeeded(projectile, PROJECTILE_ORIGIN, 0);
		}
	}
}

/*
 ================
 W_FireAxe
 ================
 */
void W_FireAxe(void)
{
	vec3_t source, dest;
	vec3_t org;

	antilag_lagmove_all_hitscan(self);

	WS_Mark(self, wpAXE);

	self->ps.wpn[wpAXE].attacks++;

	trap_makevectors(self->s.v.v_angle);

	VectorCopy(self->s.v.origin, source);
	source[2] += 16;
	VectorScale(g_globalvars.v_forward, 64, dest);
	VectorAdd(dest, source, dest)
	//source = self->s.v.origin + '0 0 16';

	traceline(PASSVEC3(source), PASSVEC3(dest), false, self);
	if (g_globalvars.trace_fraction == 1.0)
	{
		antilag_unmove_all();
		return;
	}

	VectorScale(g_globalvars.v_forward, 4, org);
	VectorSubtract(g_globalvars.trace_endpos, org, org);
// org = trace_endpos - v_forward*4;

	if ( PROG_TO_EDICT(g_globalvars.trace_ent)->s.v.takedamage)
	{
		int damage = 20; // default damage is 20

		// can't touch/damage others in race
		if (isRACE() && (PROG_TO_EDICT(g_globalvars.trace_ent)->ct == ctPlayer)
				&& (self != PROG_TO_EDICT(g_globalvars.trace_ent)))
		{
			antilag_unmove_all();
			return;
		}

		if (PROG_TO_EDICT(g_globalvars.trace_ent)->ct == ctPlayer)
		{
			WS_Mark(self, wpAXE);
			self->ps.wpn[wpAXE].hits++;
		}

		if (deathmatch > 3)
		{
			damage = 75;
		}
		else if (deathmatch == 3)
		{
			damage = k_yawnmode ? 50 : 20; // Yawnmode: 50 axe dmg in dmm3
		}

		PROG_TO_EDICT(g_globalvars.trace_ent)->axhitme = 1;
		SpawnBlood(org, damage);
		PROG_TO_EDICT(g_globalvars.trace_ent)->deathtype = dtAXE;

		T_Damage(PROG_TO_EDICT(g_globalvars.trace_ent), self, self, damage);
	}
	else
	{
		// hit wall

		//crt - get rid of axe sound for spec
		if (!isRA() || (isWinner(self) || isLoser(self)))
		{
			sound(self, CHAN_WEAPON, "player/axhit2.wav", 1, ATTN_NORM);
		}

		WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
		WriteByte( MSG_MULTICAST, TE_GUNSHOT);
		WriteByte( MSG_MULTICAST, 3);
		WriteCoord( MSG_MULTICAST, org[0]);
		WriteCoord( MSG_MULTICAST, org[1]);
		WriteCoord( MSG_MULTICAST, org[2]);
		trap_multicast(PASSVEC3(org), MULTICAST_PVS);
	}

	antilag_unmove_all();
}

//============================================================================

//============================================================================

void wall_velocity(vec3_t v)
{
	vec3_t vel;

	normalize(self->s.v.velocity, vel);

	vel[0] += g_globalvars.v_up[0] * (g_random() - 0.5)
			+ g_globalvars.v_right[0] * (g_random() - 0.5);

	vel[1] += g_globalvars.v_up[1] * (g_random() - 0.5)
			+ g_globalvars.v_right[1] * (g_random() - 0.5);
	vel[2] += g_globalvars.v_up[2] * (g_random() - 0.5)
			+ g_globalvars.v_right[2] * (g_random() - 0.5);

	VectorNormalize(vel);

	vel[0] += 2 * g_globalvars.trace_plane_normal[0];
	vel[1] += 2 * g_globalvars.trace_plane_normal[1];
	vel[2] += 2 * g_globalvars.trace_plane_normal[2];

	VectorScale(vel, 200, v);

	//return vel;
}

/*
 ================
 SpawnMeatSpray
 ================
 */
void SpawnMeatSpray(vec3_t org, vec3_t vel)
{
	gedict_t *missile;

	//vec3_t  org;

	missile = spawn();
	missile->s.v.owner = EDICT_TO_PROG(self);
	missile->s.v.movetype = MOVETYPE_BOUNCE;
	missile->isMissile = true;
	missile->s.v.solid = SOLID_NOT;

	trap_makevectors(self->s.v.angles);

	VectorCopy(vel, missile->s.v.velocity);
// missile->s.v.velocity = vel;
	missile->s.v.velocity[2] = missile->s.v.velocity[2] + 250 + 50 * g_random();

	SetVector(missile->s.v.avelocity, 3000, 1000, 2000);
// missile.avelocity = '3000 1000 2000';

// set missile duration
	missile->s.v.nextthink = g_globalvars.time + 1;
	missile->think = (func_t) SUB_Remove;

	setmodel(missile, "progs/zom_gib.mdl");
	setsize(missile, 0, 0, 0, 0, 0, 0);
	setorigin(missile, PASSVEC3(org));
}

/*
 ================
 SpawnBlood
 ================
 */
void SpawnBlood(vec3_t org, float damage)
{
	if (damage < 1)
	{
		return;
	}

	WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
	WriteByte( MSG_MULTICAST, TE_BLOOD);
	WriteByte( MSG_MULTICAST, damage);
	WriteCoord( MSG_MULTICAST, org[0]);
	WriteCoord( MSG_MULTICAST, org[1]);
	WriteCoord( MSG_MULTICAST, org[2]);
	trap_multicast(PASSVEC3(org), MULTICAST_PVS);
}

/*
 ================
 spawn_touchblood
 ================
 */
void spawn_touchblood(float damage)
{
	vec3_t vel;

	wall_velocity(vel);
	VectorScale(vel, 0.2 * 0.01, vel);
	VectorAdd(self->s.v.origin, vel, vel);
	SpawnBlood(vel, damage);
}

/*
 ==============================================================================

 MULTI-DAMAGE

 Collects multiple small damages into a single damage

 ==============================================================================
 */
gedict_t *multi_ent;
float multi_damage;
deathType_t multi_damage_type;

vec3_t blood_org;
float blood_count;

vec3_t puff_org;
float puff_count;

void ClearMultiDamage(void)
{
	multi_ent = world;
	multi_damage = 0;
	blood_count = 0;
	puff_count = 0;
	multi_damage_type = dtNONE;
}

void ApplyMultiDamage(void)
{
	if (multi_ent == world)
	{
		return;
	}

	multi_ent->deathtype = multi_damage_type;
	T_Damage(multi_ent, self, self, multi_damage);
}

void AddMultiDamage(gedict_t *hit, float damage)
{
	if (!hit)
	{
		return;
	}

	if (hit != multi_ent)
	{
		ApplyMultiDamage();
		multi_damage = damage;
		multi_ent = hit;
	}
	else
	{
		multi_damage = multi_damage + damage;
	}
}

void Multi_Finish(void)
{
	if (puff_count)
	{
		WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
		WriteByte( MSG_MULTICAST, TE_GUNSHOT);
		WriteByte( MSG_MULTICAST, puff_count);
		WriteCoord( MSG_MULTICAST, puff_org[0]);
		WriteCoord( MSG_MULTICAST, puff_org[1]);
		WriteCoord( MSG_MULTICAST, puff_org[2]);
		trap_multicast(PASSVEC3(puff_org), MULTICAST_PVS);
	}

	SpawnBlood(puff_org, blood_count);
}

void CoilgunTrail(vec3_t org, vec3_t endpos, int entnum, int color)
{
	if ((color < 1) || (color > 7))
	{
		color = 1;
	}

	if ((entnum < 0) || (entnum > MAX_CLIENTS))
	{
		entnum = 0;
	}

	if (HAVEEXTENSION(G_RAILTRAIL))
	{
		trap_railtrail(PASSVEC3(org), PASSVEC3(endpos), entnum, color);
		return;
	}

	WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
	WriteByte( MSG_MULTICAST, TE_LIGHTNING1);
	WriteShort( MSG_MULTICAST, -264 + 8 * entnum + color);
	WriteCoord( MSG_MULTICAST, org[0]);
	WriteCoord( MSG_MULTICAST, org[1]);
	WriteCoord( MSG_MULTICAST, org[2]);
	WriteCoord( MSG_MULTICAST, endpos[0]);
	WriteCoord( MSG_MULTICAST, endpos[1]);
	WriteCoord( MSG_MULTICAST, endpos[2]);

	trap_multicast(PASSVEC3(org), MULTICAST_PHS);
}
/*
 ==============================================================================
 BULLETS
 ==============================================================================
 */
/*
 ================
 TraceAttack
 ================
 */
void TraceAttack(float damage, vec3_t dir, qbool send_effects)
{
	vec3_t org, tmp;

	VectorScale(dir, 4, tmp);
	VectorSubtract(g_globalvars.trace_endpos, tmp, org);
// org = trace_endpos - dir*4;

	// can't touch/damage others in race
	if (isRACE() && (PROG_TO_EDICT(g_globalvars.trace_ent)->ct == ctPlayer)
			&& (self != PROG_TO_EDICT(g_globalvars.trace_ent)))
	{
		return;
	}

	if (PROG_TO_EDICT(g_globalvars.trace_ent)->s.v.takedamage)
	{
		if (PROG_TO_EDICT(g_globalvars.trace_ent)->ct == ctPlayer)
		{
			if ((int)self->s.v.weapon == IT_SHOTGUN)
			{
				WS_Mark(self, wpSG);
				self->ps.wpn[wpSG].hits++;
			}
			else if ((int)self->s.v.weapon == IT_SUPER_SHOTGUN)
			{
				WS_Mark(self, wpSSG);
				self->ps.wpn[wpSSG].hits++;
			}
			else
			{
				; // hmmm, make error?
			}
		}
		blood_count = blood_count + 1;
		VectorCopy(org, blood_org);	//  blood_org = org;
		AddMultiDamage(PROG_TO_EDICT(g_globalvars.trace_ent), damage);
		if (send_effects)
		{
			SpawnBlood(org, 1);
		}
	}
	else
	{
		puff_count = puff_count + 1;
		if (send_effects)
		{
			WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
			WriteByte( MSG_MULTICAST, TE_GUNSHOT);
			WriteByte( MSG_MULTICAST, 1);
			WriteCoord( MSG_MULTICAST, org[0]);
			WriteCoord( MSG_MULTICAST, org[1]);
			WriteCoord( MSG_MULTICAST, org[2]);
			trap_multicast(PASSVEC3(puff_org), MULTICAST_PVS);
		}
	}
}

/*
 ================
 FireInstaBullet

 Used by coilgun for Instagib mode, bullet doesn't stop at first player, it goes through till it hits wall
 ================
 */
void T_InstaKickback(void);
void FireInstaBullet(vec3_t dir, deathType_t deathtype)
{
	vec3_t src, dst, tmp;
	int depth, solid;
	float fraction;
	gedict_t *ignore;

	if (cvar("k_cg_kb"))
	{
		newmis = spawn();
		g_globalvars.newmis = EDICT_TO_PROG(newmis);
		newmis->s.v.owner = EDICT_TO_PROG(self);
		newmis->s.v.movetype = MOVETYPE_FLYMISSILE;
		newmis->isMissile = true;
		newmis->s.v.solid = SOLID_BBOX;

		trap_makevectors(self->s.v.v_angle);
		aim(newmis->s.v.velocity);	// = aim(self, 1000);
		VectorScale(newmis->s.v.velocity, 1000, newmis->s.v.velocity);
		vectoangles(newmis->s.v.velocity, newmis->s.v.angles);
		newmis->touch = (func_t) T_InstaKickback;
		newmis->voided = 0;

		newmis->s.v.nextthink = g_globalvars.time + 1;
		newmis->think = (func_t) SUB_Remove;
		newmis->classname = "kickback";
		setmodel(newmis, "");
		setsize(newmis, 0, 0, 0, 0, 0, 0);

		setorigin(newmis, self->s.v.origin[0] + g_globalvars.v_forward[0] * 8,
					self->s.v.origin[1] + g_globalvars.v_forward[1] * 8,
					self->s.v.origin[2] + g_globalvars.v_forward[2] * 8 + 16);
	}

	ClearMultiDamage();
	multi_damage_type = deathtype;

	// init src
	trap_makevectors(self->s.v.v_angle);
	VectorScale(g_globalvars.v_forward, 10, tmp);
	VectorAdd(self->s.v.origin, tmp, src);
	src[2] = self->s.v.absmin[2] + self->s.v.size[2] * 0.7;

	for (ignore = self, depth = 0; depth < 32; depth++)
	{
//		G_sprint( self, 2, "depth %d\n", depth); // DEBUG!!!!!

		// init dst
		VectorScale(dir, 8192, tmp);
		VectorAdd(src, tmp, dst);

		traceline(PASSVEC3(src), PASSVEC3(dst), false, ignore);

		VectorScale(dir, 4, tmp);
		VectorSubtract(g_globalvars.trace_endpos, tmp, puff_org); // puff_org = trace_endpos - dir*4;

		// save trace info, since TraceAttack() may modifie it
		ignore = PROG_TO_EDICT(g_globalvars.trace_ent);
		fraction = g_globalvars.trace_fraction;
		solid = ignore->s.v.solid;

		// next interation we start traceline() from trace_endpos
		VectorCopy(g_globalvars.trace_endpos, src);

//		G_sprint( self, 2, "fraction %f\n", fraction); // DEBUG!!!!!
//		G_sprint( self, 2, "solid %d, %s\n", solid, ignore->netname); // DEBUG!!!!!

		TraceAttack(4, dir, false);

		// this is something like "fix" for one bullet hit more than one player?
		if (depth > 1)
		{
			WS_Mark(self, wpSG);
			self->ps.wpn[wpSG].hits--;

			if (depth > self->ps.i_maxmultigibs)
			{
				self->ps.i_maxmultigibs = depth;
			}
		}

		if (fraction == 1.0)
		{
			break; // no obstacle
		}

		if (solid != SOLID_SLIDEBOX)
		{
			break; // obstacle not a player/monster, probably something solid like wall or something
		}
	}

	if (depth > 1)
	{
		self->ps.i_multigibs++;
	}

	ApplyMultiDamage();
	Multi_Finish();

	VectorCopy(self->s.v.origin, tmp);	//tmp = self->s.v.origin + '0 0 16';
	tmp[2] += 16;
	CoilgunTrail(tmp, src, NUM_FOR_EDICT(self), iKey(self, "railcolor"));
}

/*
 ================
 FireBullets

 Used by shotgun, super shotgun, and enemy soldier firing
 Go to the trouble of combining multiple pellets into a single damage call.
 ================
 */
void FireBullets(float shotcount, vec3_t dir, float spread_x, float spread_y, float spread_z,
					deathType_t deathtype)
{
	vec3_t direction;
	vec3_t src, tmp, tmp2;
	qbool classic_shotgun = cvar("k_classic_shotgun");
	qbool non_random_bullets = (k_yawnmode
			|| (!match_in_progress && self && (self->ct == ctPlayer) && iKey(self, "nrb")));
	qbool do_antilag = (self->ct == ctPlayer); // monsters fire through here too

	trap_makevectors(self->s.v.v_angle);
	VectorScale(g_globalvars.v_forward, 10, tmp);
	VectorAdd(self->s.v.origin, tmp, src);
	//src = self->s.v.origin + v_forward*10;
	src[2] = self->s.v.absmin[2] + self->s.v.size[2] * 0.7;

	ClearMultiDamage();
	multi_damage_type = deathtype;

	if (do_antilag)
	{
		antilag_lagmove_all_hitscan(self);
	}

	if (cvar("k_instagib"))
	{
		traceline(PASSVEC3(src), src[0] + dir[0] * 8192, src[1] + dir[1] * 8192,
					src[2] + dir[2] * 8192, false, self);
	}
	else
	{
		traceline(PASSVEC3(src), src[0] + dir[0] * 2048, src[1] + dir[1] * 2048,
					src[2] + dir[2] * 2048, false, self);
	}

	VectorScale(dir, 4, tmp);
	VectorSubtract(g_globalvars.trace_endpos, tmp, puff_org);	// puff_org = trace_endpos - dir*4;

	while (shotcount > 0)
	{
		if (non_random_bullets)
		{
			if (shotcount == 1)
			{
				VectorClear(tmp);
				VectorClear(tmp2);
			}
			else if (shotcount == 2)
			{
				VectorClear(tmp);
				VectorClear(tmp2);
			}
			else if (shotcount == 3)
			{
				VectorClear(tmp);
				VectorScale(g_globalvars.v_up, 1.00 * spread_y, tmp2);
			}
			else if (shotcount == 4)
			{
				VectorClear(tmp);
				VectorScale(g_globalvars.v_up, -1.00 * spread_y, tmp2);
			}
			else if (shotcount == 5)
			{
				VectorScale(g_globalvars.v_right, 1.00 * spread_x, tmp);
				VectorClear(tmp2);
			}
			else if (shotcount == 6)
			{
				VectorScale(g_globalvars.v_right, -1.00 * spread_x, tmp);
				VectorClear(tmp2);
			}
			else if (shotcount == 7)
			{
				VectorClear(tmp);
				VectorScale(g_globalvars.v_up, 0.50 * spread_y, tmp2);
			}
			else if (shotcount == 8)
			{
				VectorClear(tmp);
				VectorScale(g_globalvars.v_up, -0.50 * spread_y, tmp2);
			}
			else if (shotcount == 9)
			{
				VectorScale(g_globalvars.v_right, 0.50 * spread_x, tmp);
				VectorClear(tmp2);
			}
			else if (shotcount == 10)
			{
				VectorScale(g_globalvars.v_right, -0.50 * spread_x, tmp);
				VectorClear(tmp2);
			}
			else if (shotcount == 11)
			{
				VectorScale(g_globalvars.v_right, 0.50 * spread_x, tmp);
				VectorScale(g_globalvars.v_up, 0.50 * spread_y, tmp2);
			}
			else if (shotcount == 12)
			{
				VectorScale(g_globalvars.v_right, 0.50 * spread_x, tmp);
				VectorScale(g_globalvars.v_up, -0.50 * spread_y, tmp2);
			}
			else if (shotcount == 13)
			{
				VectorScale(g_globalvars.v_right, -0.50 * spread_x, tmp);
				VectorScale(g_globalvars.v_up, -0.50 * spread_y, tmp2);
			}
			else if (shotcount == 14)
			{
				VectorScale(g_globalvars.v_right, -0.50 * spread_x, tmp);
				VectorScale(g_globalvars.v_up, 0.50 * spread_y, tmp2);
			}
			else if (shotcount == 15)
			{
				VectorScale(g_globalvars.v_right, 0.25 * spread_x, tmp);
				VectorScale(g_globalvars.v_up, 0.25 * spread_y, tmp2);
			}
			else if (shotcount == 16)
			{
				VectorScale(g_globalvars.v_right, 0.25 * spread_x, tmp);
				VectorScale(g_globalvars.v_up, -0.25 * spread_y, tmp2);
			}
			else if (shotcount == 17)
			{
				VectorScale(g_globalvars.v_right, -0.25 * spread_x, tmp);
				VectorScale(g_globalvars.v_up, -0.25 * spread_y, tmp2);
			}
			else if (shotcount == 18)
			{
				VectorScale(g_globalvars.v_right, -0.25 * spread_x, tmp);
				VectorScale(g_globalvars.v_up, 0.25 * spread_y, tmp2);
			}
			else if (shotcount == 19)
			{
				VectorScale(g_globalvars.v_right, -1.00 * spread_x, tmp);
				VectorClear(tmp2);
			}
			else if (shotcount == 20)
			{
				VectorClear(tmp);
				VectorClear(tmp2);
			}
			else if (shotcount == 21)
			{
				VectorScale(g_globalvars.v_right, 1.00 * spread_x, tmp);
				VectorClear(tmp2);
			}
			else
			{
				// No design for this bullet, place it in the middle
				VectorClear(tmp);
				VectorClear(tmp2);
			}

			VectorAdd(dir, tmp, direction);
			VectorAdd(direction, tmp2, direction);
		}
		else
		{
			VectorScale(g_globalvars.v_right, crandom() * spread_x, tmp);
			VectorAdd(dir, tmp, direction);
			VectorScale(g_globalvars.v_up, crandom() * spread_y, tmp);
			VectorAdd(direction, tmp, direction);
		}

//		direction = dir + crandom()*spread[0]*v_right + crandom()*spread[1]*v_up;
		if (cvar("k_instagib"))
		{
			VectorScale(direction, 8192, tmp);
		}
		else
		{
			VectorScale(direction, 2048, tmp);
		}

		VectorAdd(src, tmp, tmp);
		traceline(PASSVEC3(src), PASSVEC3(tmp), false, self);
		if (g_globalvars.trace_fraction != 1.0)
		{
			TraceAttack(4, direction, classic_shotgun);
		}

		shotcount = shotcount - 1;
	}

	if (do_antilag)
	{
		antilag_unmove_all();
	}

	ApplyMultiDamage();
	if (!classic_shotgun)
	{
		Multi_Finish();
	}
}

void SendWeaponKick(int kick)
{
	g_globalvars.msg_entity = EDICT_TO_PROG(self);
	WriteByte(MSG_MULTICAST, kick);
	trap_multicast(0, 0, 0, MULTICAST_ONE_R);
}

/*
 ================
 W_FireShotgun
 ================
 */

#ifdef HITBOXCHECK

void W_FireShotgun(void)
{
	qbool classic_shotgun = cvar("k_classic_shotgun");
	vec3_t dir, s_dir, src, o_src, eorg, tmp;
	float offset;
	int bullets = bound(1, cvar("k_hitboxcheck_bullets"), 64), color = iKey(self, "railcolor"), b;

	WS_Mark(self, wpSG);
	self->ps.wpn[wpSG].attacks += bullets;

	sound(self, CHAN_WEAPON, "weapons/guncock.wav", 1, ATTN_NORM);

	SendWeaponKick(SVC_SMALLKICK);

	trap_makevectors(self->s.v.v_angle);
	// make dir
	VectorCopy(g_globalvars.v_forward, dir);
	// make scaled dir
	VectorScale(dir, 8000, s_dir);
	// make source
	VectorScale(dir, 10, tmp);
	VectorAdd(self->s.v.origin, tmp, src);
	src[2] = self->s.v.absmin[2] + self->s.v.size[2] * 0.7;

	// prepare multi damage
	ClearMultiDamage();
	multi_damage_type = dtSG;

	// make puff
	traceline(PASSVEC3(src), src[0] + s_dir[0], src[1] + s_dir[1], src[2] + s_dir[2], false, self);
	VectorScale(dir, 4, tmp);
	VectorSubtract(g_globalvars.trace_endpos, tmp, puff_org);

	// fire each bullet
	for (offset = -(float)(bullets - 1) / 2, b = bullets; b > 0; b--, offset++)
	{
		// calculate where trace start
		VectorMA(src, offset, g_globalvars.v_right, o_src);
		// calculate where trace should end
		VectorAdd(o_src, s_dir, eorg);
		traceline(PASSVEC3(o_src), PASSVEC3(eorg), false, self);
		if (g_globalvars.trace_fraction != 1.0)
		{
			TraceAttack(1, dir, classic_shotgun);
		}

		if ((b == bullets) || (b == 1))
		{
			CoilgunTrail(o_src, g_globalvars.trace_endpos, NUM_FOR_EDICT(self), color);
		}
	}

	// finish multi damage
	ApplyMultiDamage();
	if (!classic_shotgun)
	{
		Multi_Finish();
	}
}
#else
void W_FireShotgun(void)
{
	vec3_t dir;
	int bullets = 6;

	WS_Mark(self, wpSG);

	if (cvar("k_instagib"))
	{
		self->ps.wpn[wpSG].attacks++;
	}
	else
	{
		self->ps.wpn[wpSG].attacks += bullets;
	}

	if (cvar("k_instagib_custom_models") && cvar("k_instagib"))
	{
		sound(self, CHAN_WEAPON, "weapons/coilgun.wav", 1, ATTN_NORM);
	}
	else
	{
		sound(self, CHAN_WEAPON, "weapons/guncock.wav", 1, ATTN_NORM);
	}

	SendWeaponKick(SVC_SMALLKICK);

	if (match_in_progress == 2)
	{
		if ((deathmatch != 4) && !k_bloodfest)
		{
			self->s.v.currentammo = --(self->s.v.ammo_shells);
			AmmoUsed(self);
		}
	}

	//dir = aim (self, 100000);
	aim(dir);
	if (cvar("k_instagib"))
	{
		antilag_lagmove_all_hitscan(self); // we can do the antilag check out here in instagib since knockback doesn't matter
		FireInstaBullet(dir, dtSG);
		antilag_unmove_all();
	}
	else
	{
		FireBullets(bullets, dir, 0.04, 0.04, 0, dtSG);
	}
}
#endif

/*
 ================
 W_FireSuperShotgun
 ================
 */
void W_FireSuperShotgun(void)
{
	vec3_t dir;
	int bullets = (k_yawnmode ? 21 : 14);

	if (self->s.v.currentammo == 1)
	{
		W_FireShotgun();

		return;
	}

	WS_Mark(self, wpSSG);

	self->ps.wpn[wpSSG].attacks += bullets;

	sound(self, CHAN_WEAPON, "weapons/shotgn2.wav", 1, ATTN_NORM);

	SendWeaponKick(SVC_BIGKICK);

	if (match_in_progress == 2)
	{
		if ((deathmatch != 4) && !k_bloodfest)
		{
			self->s.v.currentammo = self->s.v.ammo_shells = self->s.v.ammo_shells - 2;
			AmmoUsed(self);
		}
	}

	//dir = aim (self, 100000);
	aim(dir);
	if (k_yawnmode)
	{
		// Yawnmode: larger SSG spread, higher reload time, more damage
		// - Molgrum
		FireBullets(bullets, dir, 0.18, 0.12, 0, dtSSG);
	}
	else
	{
		FireBullets(bullets, dir, 0.14, 0.08, 0, dtSSG);
	}
}

/*
 ==============================================================================

 ROCKETS

 ==============================================================================
 */

void FixQuad(gedict_t *owner)
{
	// well, quaded rocket is no more quaded after owner is dead,
	// at the same time that still allow apply full quad damage to nearby players in case of "quad bore"
	if ((owner->ct == ctPlayer) && ISDEAD(owner))
	{
		owner->super_damage_finished = 0;
	}
}

void T_InstaKickback(void)
{
	vec3_t tmp;

	if (other == PROG_TO_EDICT(self->s.v.owner))
	{
		return;		// don't explode on owner
	}

	if (self->voided)
	{
		return;
	}

	self->voided = 1;
	if (trap_pointcontents(PASSVEC3(self->s.v.origin)) == CONTENT_SKY)
	{
		ent_remove(self);

		return;
	}

	T_RadiusDamage(self, PROG_TO_EDICT(self->s.v.owner), 120, other, dtRL);
	normalize(self->s.v.velocity, tmp);
	VectorScale(tmp, -8, tmp);
	VectorAdd(self->s.v.origin, tmp, self->s.v.origin)
	ent_remove(self);
}

/*
 * Where the owner's splash goes off, for a rocket that hit something in the
 * catch-up, which marks it FL_GODMODE: along the rocket's path up to whatever is
 * in the way at the time of asking, and on from there by as far as a platform
 * the rocket hit is reckoned to have moved.
 */
static void T_MissileExplode_Place(gedict_t *e)
{
	gedict_t *trace_hit;
	vec3_t trav_off;

	traceline(PASSVEC3(e->oldangles), PASSVEC3(e->s.v.origin), true, e);
	trap_setorigin(NUM_FOR_EDICT(e), PASSVEC3(g_globalvars.trace_endpos));

	trace_hit = e->oldenemy;
	if (trace_hit != NULL)
	{
		if (trace_hit->antilag_data != NULL && trace_hit->s.v.solid == SOLID_BSP)
		{
			// add platform travel velocity * delay to the rocket position
			// this is a hack that could misbehave in certain circumstances
			VectorScale(trace_hit->s.v.velocity, e->gravity + 0.040, trav_off);
			VectorAdd(e->s.v.origin, trav_off, trav_off);
			trap_setorigin(NUM_FOR_EDICT(e), PASSVEC3(trav_off));
		}
	}
}

void T_MissileExplode_Antilag(void)
{
	gedict_t *own = PROG_TO_EDICT(self->s.v.owner);
	gedict_t *head;
	deathType_t dtype = self->deathtype;

	if ((int)self->s.v.flags & FL_GODMODE)
	{
		T_MissileExplode_Place(self);
	}

	// Racers are not solid, so the search below would not find the owner. Do
	// what T_RadiusDamage() does in race.
	if (isRACE())
	{
		own->s.v.solid = SOLID_BBOX;
		T_RadiusDamageApply(self, own, own, 120, dtype);
		own->s.v.solid = SOLID_NOT;
		ent_remove(self);

		return;
	}

	// found with findradius(), as T_RadiusDamage() finds them, so that the
	// radius is cropped the same way
	head = trap_findradius(world, self->s.v.origin, 160);

	while (head)
	{
		if (head == own)
		{
			T_RadiusDamageApply(self, own, head, 120, dtype);
		}

		head = trap_findradius(head, self->s.v.origin, 160);
	}
	ent_remove(self);
}

/*
 * A player's own splash that waits for their weapon clock carries this
 * classname, so that it can be found by it.
 */
#define OWN_SPLASH_CLASSNAME	"own_splash"

/*
 * How long after it is due by the server's clock such a splash lands anyway,
 * when the player's commands have stopped coming.
 */
#define OWN_SPLASH_GRACE		0.1

/*
 * Whether a player's own splash is timed on their weapon clock rather than the
 * server's: for a client that predicts its kick, which is then told when it is
 * due and where it goes off, so that it lands between the same two of the
 * player's commands on both sides.
 */
static qbool OwnSplashOnClock(gedict_t *owner)
{
	return (owner->ct == ctPlayer) && Prediction_ClientReady(owner) && (T_OwnSplashScale(owner) != 0);
}

/*
 * Lands the owner's splash once their weapon clock has reached due: now if it
 * already has, or else from PlayerBeforeMove(), before the first command that
 * finds it there moves them. Until then it can be found with NextOwnSplash().
 * Its own think lands it anyway a little after it is due by the server's clock,
 * so that a player whose commands stop coming cannot hold it off.
 */
static void OwnSplashLand(gedict_t *splash, gedict_t *owner, float fire_clock, float due)
{
	gedict_t *oself;

	if (owner->client_time >= due)
	{
		oself = self;
		self = splash;
		T_MissileExplode_Antilag();
		self = oself;

		return;
	}

	// Where it goes off is settled now rather than when it lands, as that is
	// the point the client is told and kicks the player from.
	if ((int)splash->s.v.flags & FL_GODMODE)
	{
		T_MissileExplode_Place(splash);
		splash->s.v.flags = (int)splash->s.v.flags & ~FL_GODMODE;
	}

	splash->classname = OWN_SPLASH_CLASSNAME;
	splash->fire_clock = fire_clock;
	splash->splash_due = due;
	splash->s.v.nextthink = g_globalvars.time + (due - owner->client_time) + OWN_SPLASH_GRACE;
	splash->think = (func_t) T_MissileExplode_Antilag;
}

/*
 * The next of the player's own splashes that wait for their weapon clock, after
 * from in the order of the entities; from world for the first, and NULL after
 * the last.
 */
gedict_t* NextOwnSplash(gedict_t *from, gedict_t *owner)
{
	while ((from = ez_find(from, OWN_SPLASH_CLASSNAME)))
	{
		if (PROG_TO_EDICT(from->s.v.owner) == owner)
		{
			return from;
		}
	}

	return NULL;
}

/*
 * Lands those of the player's own splashes that are due by clock, their
 * client_time from before the command that is about to move them, and says
 * whether there were any. A splash can kill the player.
 */
qbool LandDueOwnSplashes(gedict_t *player, float clock)
{
	gedict_t *splash, *next, *oself;
	qbool landed = false;

	// Splashes wait only under antilag 1, and this is asked on every command.
	if (!IsAntilag1())
	{
		return false;
	}

	for (splash = NextOwnSplash(world, player); splash; splash = next)
	{
		// landing it removes it
		next = NextOwnSplash(splash, player);

		if (splash->splash_due <= clock)
		{
			oself = self;
			self = splash;
			T_MissileExplode_Antilag();
			self = oself;
			landed = true;
		}
	}

	return landed;
}

// A player who leaves takes the splashes still waiting for their clock along.
void RemoveOwnSplashes(gedict_t *player)
{
	gedict_t *splash, *next;

	for (splash = NextOwnSplash(world, player); splash; splash = next)
	{
		next = NextOwnSplash(splash, player);
		ent_remove(splash);
	}
}

void T_MissileTouch(void)
{
	float damg;
	vec3_t tmp;

	if (other == PROG_TO_EDICT(self->s.v.owner))
	{
		return;		// don't explode on owner
	}

	// race rockets can only hit the world
	if (isRACE() && (other->s.v.solid != SOLID_BSP))
	{
		return;
	}

	if (self->voided)
	{
		return;
	}

	self->voided = 1;
	if (trap_pointcontents(PASSVEC3(self->s.v.origin)) == CONTENT_SKY)
	{
		ent_remove(self);

		return;
	}

	FixQuad(PROG_TO_EDICT(self->s.v.owner));

	// shamblers only take half damage from rockets
	if (streq(other->classname, "monster_shambler") && !cvar("k_bloodfest"))
	{
		damg = 55;
	}
	else
	{
		// 110 dmg on direct hits for all other cases
		damg = 110;
	}

	if (other->s.v.takedamage)
	{
		if (other->ct == ctPlayer)
		{
			WS_Mark(PROG_TO_EDICT(self->s.v.owner), wpRL);
			PROG_TO_EDICT(self->s.v.owner)->ps.wpn[wpRL].hits++;
		}
	}

	if (ISLIVE(other))
	{
		other->deathtype = dtRL;
		T_Damage(other, self, PROG_TO_EDICT(self->s.v.owner), damg);
	}

	// don't do radius damage to the other, because all the damage
	// was done in the impact
	if (antilag_projectile_cap_ms()) // handle the owner's splash separately
	{
		float delay, speed, lead;
		vec3_t diff, traveled, flown;
		gedict_t *owner = PROG_TO_EDICT(self->s.v.owner);
		gedict_t *local_explosion;
		gedict_t *oself;
		// The catch-up leaves the rocket's start position in oldangles, and the
		// delay below is measured from it. A rocket that was not caught up, fired
		// in another antilag mode or by a monster, has none and is not ahead of
		// anything.
		qbool caught_up = !VectorCompareF(self->oldangles, 0, 0, 0);

		T_RadiusDamage_Ignore2(self, PROG_TO_EDICT(self->s.v.owner), 120, other, PROG_TO_EDICT(self->s.v.owner), dtRL);
		local_explosion = spawn();

		VectorSubtract(self->s.v.origin, self->oldangles, diff);

		trap_setorigin(NUM_FOR_EDICT(local_explosion), PASSVEC3(self->s.v.origin));
		VectorCopy(self->oldangles, local_explosion->oldangles);
		local_explosion->s.v.owner = self->s.v.owner;
		local_explosion->oldenemy = other;
		local_explosion->deathtype = dtRL;

		if ((int)self->s.v.flags & FL_GODMODE)
		{
			local_explosion->s.v.flags = (int)self->s.v.flags | FL_GODMODE;
		}
		else
		{
			VectorScale(self->s.v.velocity, g_globalvars.time - self->rad_time, traveled);
			VectorAdd(self->oldangles, traveled, self->oldangles);
			VectorSubtract(self->s.v.origin, self->oldangles, diff);
		}

		speed = vlen(self->s.v.velocity);
		delay = (caught_up && (speed > 0)) ? ((vlen(diff) / speed) - 0.038) : 0;

		local_explosion->gravity = g_globalvars.time - time_corrected;

		if (OwnSplashOnClock(owner))
		{
			/*
			 * The same delay, on the owner's clock from the shot: as long as the
			 * rocket took from the muzzle to here, less the same allowance. It
			 * is measured from the explosion's copy of where the catch-up
			 * started, which a late hit has not moved on.
			 */
			VectorSubtract(local_explosion->s.v.origin, local_explosion->oldangles, flown);
			lead = (caught_up && (speed > 0)) ? ((vlen(flown) / speed) - 0.038f) : 0;
			OwnSplashLand(local_explosion, owner, self->fire_clock,
							self->fire_clock + ((lead > 0.013f) ? lead : 0));
		}
		else if (delay > 0.013)
		{
			local_explosion->s.v.nextthink = g_globalvars.time + delay;
			local_explosion->think = (func_t)T_MissileExplode_Antilag;
		}
		else
		{
			oself = self;
			self = local_explosion;
			T_MissileExplode_Antilag();
			self = oself;
		}
	}
	else
	{
		T_RadiusDamage(self, PROG_TO_EDICT(self->s.v.owner), 120, other, dtRL);
	}

//  sound (self, CHAN_WEAPON, "weapons/r_exp3.wav", 1, ATTN_NORM);
	normalize(self->s.v.velocity, tmp);
	VectorScale(tmp, -8, tmp);
	VectorAdd(self->s.v.origin, tmp, self->s.v.origin)
// self->s.v.origin = self->s.v.origin - 8 * normalize(self->s.v.velocity);
	WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
	WriteByte( MSG_MULTICAST, TE_EXPLOSION);
	WriteCoord( MSG_MULTICAST, self->s.v.origin[0]);
	WriteCoord( MSG_MULTICAST, self->s.v.origin[1]);
	WriteCoord( MSG_MULTICAST, self->s.v.origin[2]);
	trap_multicast(PASSVEC3(self->s.v.origin), MULTICAST_PHS);

	ent_remove(self);
}

/*
 ================
 W_FireRocket
 ================
 */

void W_FireRocket(void)
{
	WS_Mark(self, wpRL);

	self->ps.wpn[wpRL].attacks++;

	if (match_in_progress == 2)
	{
		if ((deathmatch != 4) && !k_bloodfest)
		{
			self->s.v.currentammo = self->s.v.ammo_rockets = self->s.v.ammo_rockets - 1;
			AmmoUsed(self);
		}
	}

	sound(self, CHAN_WEAPON, "weapons/sgun1.wav", 1, ATTN_NORM);

	SendWeaponKick(SVC_SMALLKICK);

	newmis = spawn();
	g_globalvars.newmis = EDICT_TO_PROG(newmis);
	newmis->s.v.owner = EDICT_TO_PROG(self);
	newmis->s.v.movetype = MOVETYPE_FLYMISSILE;
	newmis->isMissile = true;
	newmis->s.v.solid = (isRACE() ? SOLID_TRIGGER : SOLID_BBOX);

	// set newmis speed
	trap_makevectors(self->s.v.v_angle);
	aim(newmis->s.v.velocity);	// = aim(self, 1000);
	if (cvar("k_midair") && (self->super_damage_finished > g_globalvars.time))
	{
		VectorScale(newmis->s.v.velocity, 2000, newmis->s.v.velocity);
		newmis->s.v.effects = EF_BLUE;
	}
	else
	{
		VectorScale(newmis->s.v.velocity, 1000, newmis->s.v.velocity);
	}

	vectoangles(newmis->s.v.velocity, newmis->s.v.angles);

	newmis->touch = (func_t) T_MissileTouch;
	newmis->voided = 0;

	// set newmis duration
	newmis->s.v.nextthink = g_globalvars.time + 10;
	newmis->think = (func_t) SUB_Remove;
	newmis->classname = "rocket";

	setmodel(newmis, "progs/missile.mdl");
	setsize(newmis, 0, 0, 0, 0, 0, 0);

	// setorigin (newmis, self->s.v.origin + v_forward*8 + '0 0 16');
	setorigin(newmis, self->s.v.origin[0] + g_globalvars.v_forward[0] * 8,
				self->s.v.origin[1] + g_globalvars.v_forward[1] * 8,
				self->s.v.origin[2] + g_globalvars.v_forward[2] * 8 + 16);
	VectorCopy(newmis->s.v.origin, newmis->pos1);

	// midair 
	VectorCopy(self->s.v.origin, newmis->s.v.oldorigin);
	newmis->rad_time = g_globalvars.time;

	// before the catch-up, which can run the rocket into something
	newmis->fire_clock = self->client_time;

	antilag_lagmove_all_proj(self, newmis);
	ScheduleProjectileSendIfLive(newmis);

#ifdef BOT_SUPPORT
	if (ProjectileIsLive(newmis))
	{
		BotsRocketSpawned(newmis);
	}
#endif

	if (antilag_projectile_cap_ms())
	{
		g_globalvars.newmis = EDICT_TO_PROG(world);
		newmis = world;
	}
}

/*
 ===============================================================================
 LIGHTNING
 ===============================================================================
 */

void LightningHit(gedict_t *from, float damage)
{
	if (PROG_TO_EDICT(g_globalvars.trace_ent)->ct == ctPlayer)
	{
		WS_Mark(from, wpLG);
		from->ps.wpn[wpLG].hits++;
		from->ps.wpn[wpLG].lastfraghits++;
	}

	WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
	WriteByte( MSG_MULTICAST, TE_LIGHTNINGBLOOD);
	WriteCoord( MSG_MULTICAST, g_globalvars.trace_endpos[0]);
	WriteCoord( MSG_MULTICAST, g_globalvars.trace_endpos[1]);
	WriteCoord( MSG_MULTICAST, g_globalvars.trace_endpos[2]);
	trap_multicast(PASSVEC3(g_globalvars.trace_endpos), MULTICAST_PVS);

	PROG_TO_EDICT(g_globalvars.trace_ent)->deathtype = dtLG_BEAM;
	T_Damage(PROG_TO_EDICT(g_globalvars.trace_ent), from, from, damage);
}

/*
 =================
 LightningDamage
 =================
 */
void LightningDamage(vec3_t p1, vec3_t p2, gedict_t *from, float damage)
{
	qbool do_antilag = (from->ct == ctPlayer); // monsters fire through here too
	if (do_antilag)
	{
		antilag_lagmove_all_hitscan(from);
	}

	traceline(PASSVEC3(p1), PASSVEC3(p2), false, from);

	if (do_antilag)
	{
		antilag_unmove_all();
	}

	if (PROG_TO_EDICT(g_globalvars.trace_ent)->s.v.takedamage)
	{
		if (lgc_enabled())
		{
			lgc_register_hit(p1, from, PROG_TO_EDICT(g_globalvars.trace_ent));
		}

		LightningHit(from, damage);

		// this code cause "dm6 secret door bug"
		if (from->ct == ctPlayer)
		{
			gedict_t *gre = PROG_TO_EDICT(from->s.v.groundentity);

			if (gre && (gre == PROG_TO_EDICT(g_globalvars.trace_ent))
					&& streq(gre->classname, "door"))
			{
				PROG_TO_EDICT(g_globalvars.trace_ent)->s.v.velocity[2] += 400;
			}
		}
	}
	else if (lgc_enabled())
	{
		lgc_register_miss(p1, from);
	}
}

void W_FireLightning(void)
{
	vec3_t org;
	float cells;
	vec3_t tmp;

	if ((self->s.v.ammo_cells < 1) || (match_in_progress == 1))
	{
		self->s.v.weapon = W_BestWeapon();
		W_SetCurrentAmmo();

		return;
	}

	trap_makevectors(self->s.v.v_angle);

// explode if under water
	if ((self->s.v.waterlevel > 1) && (match_in_progress == 2))
	{
		if (isRA() || isCA() || k_bloodfest)
		{
			self->s.v.ammo_cells = 0;
			W_SetCurrentAmmo();
			AmmoUsed(self);

			return;
		}

		if (deathmatch > 3)
		{
			// Yawnmode: this always kills the player that discharges in dmm4
			// - Molgrum
			if (k_yawnmode || (g_random() <= 0.5))
			{
				self->deathtype = dtLG_DIS_SELF;
				T_Damage(self, self, self, 4000);

				return;
			}
			else
			{
				cells = self->s.v.ammo_cells;
				self->s.v.ammo_cells = 0;
				W_SetCurrentAmmo();
				AmmoUsed(self);

				if (!cvar("k_dis"))
				{
					return;
				}

				antilag_lagmove_all_hitscan(self);
				T_RadiusDamage(self, self, 35 * cells, world, dtLG_DIS);
				antilag_unmove_all();

				return;
			}
		}
		else
		{
			cells = self->s.v.ammo_cells;
			self->s.v.ammo_cells = 0;
			W_SetCurrentAmmo();
			AmmoUsed(self);

			if (!cvar("k_dis"))
			{
				return;
			}

			antilag_lagmove_all_hitscan(self);
			T_RadiusDamage(self, self, 35 * cells, world, dtLG_DIS);
			antilag_unmove_all();

			return;
		}
	}

	WS_Mark(self, wpLG);

	self->ps.wpn[wpLG].attacks++;
	self->ps.wpn[wpLG].lastfragattacks++;

	if (self->t_width < g_globalvars.time)
	{
		sound(self, CHAN_WEAPON, "weapons/lhit.wav", 1, ATTN_NORM);
		self->t_width = g_globalvars.time + 0.6;
	}

	SendWeaponKick(SVC_SMALLKICK);

	if (match_in_progress == 2)
	{
		if ((deathmatch != 4) && !k_bloodfest)
		{
			self->s.v.currentammo = self->s.v.ammo_cells = self->s.v.ammo_cells - 1;
			AmmoUsed(self);
		}
	}

	VectorCopy(self->s.v.origin, org);	//org = self->s.v.origin + '0 0 16';
	org[2] += 16;

	traceline(PASSVEC3(org), org[0] + g_globalvars.v_forward[0] * 600,
				org[1] + g_globalvars.v_forward[1] * 600, org[2] + g_globalvars.v_forward[2] * 600,
				true, self);

	WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
	WriteByte( MSG_MULTICAST, TE_LIGHTNING2);
	WriteEntity( MSG_MULTICAST, self);
	WriteCoord( MSG_MULTICAST, org[0]);
	WriteCoord( MSG_MULTICAST, org[1]);
	WriteCoord( MSG_MULTICAST, org[2]);
	WriteCoord( MSG_MULTICAST, g_globalvars.trace_endpos[0]);
	WriteCoord( MSG_MULTICAST, g_globalvars.trace_endpos[1]);
	WriteCoord( MSG_MULTICAST, g_globalvars.trace_endpos[2]);

	trap_multicast(PASSVEC3(org), MULTICAST_PHS);

	VectorScale(g_globalvars.v_forward, 4, tmp);
	VectorAdd(g_globalvars.trace_endpos, tmp, tmp);
// qqshka - not from 'self->s.v.origin' but from 'org'
//	LightningDamage( self->s.v.origin, tmp, self, 30 );
	LightningDamage(org, tmp, self, 30);
}

//=============================================================================

/*
 * A grenade goes off, as its fuse runs out or as it hits something that takes
 * aim damage.
 *
 * When the fuse runs out, an owner whose splash is timed on their weapon clock
 * gets theirs apart from everyone else, from where the grenade went off, once
 * their clock is as far past the shot as the fuse is long; see OwnSplashLand().
 * Their client can then predict its kick, as it does a rocket's. The catch-up
 * took its time off the fuse, so the fuse runs out about that much before then
 * on their clock. A grenade that goes off as it hits someone is not predicted,
 * and its splash hurts everyone at once as it always has.
 */
static void GrenadeDetonate(qbool fuse)
{
	gedict_t *owner = PROG_TO_EDICT(self->s.v.owner);
	gedict_t *splash;

	if (self->voided)
	{
		return;
	}

	self->voided = 1;

	FixQuad(PROG_TO_EDICT(self->s.v.owner));

	// shamblers only take half damage from grenades
	if (streq(self->classname, "monster_shambler") && !cvar("k_bloodfest"))
	{
		T_RadiusDamage(self, PROG_TO_EDICT(self->s.v.owner), 60, world, dtGL);
	}
	else if (fuse && self->fire_clock && OwnSplashOnClock(owner))
	{
		T_RadiusDamage_Ignore2(self, owner, 120, world, owner, dtGL);

		splash = spawn();
		trap_setorigin(NUM_FOR_EDICT(splash), PASSVEC3(self->s.v.origin));
		splash->s.v.owner = self->s.v.owner;
		splash->deathtype = dtGL;

		// the fuse W_FireGrenade() lights
		OwnSplashLand(splash, owner, self->fire_clock, self->fire_clock + 2.5f);
	}
	else
	{
		T_RadiusDamage(self, PROG_TO_EDICT(self->s.v.owner), 120, world, dtGL);
	}

	WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
	WriteByte( MSG_MULTICAST, TE_EXPLOSION);
	WriteCoord( MSG_MULTICAST, self->s.v.origin[0]);
	WriteCoord( MSG_MULTICAST, self->s.v.origin[1]);
	WriteCoord( MSG_MULTICAST, self->s.v.origin[2]);
	trap_multicast(PASSVEC3(self->s.v.origin), MULTICAST_PHS);

	ent_remove(self);
}

/*
 * A grenade's think, which is its fuse. The bots' think hands back to it when
 * it runs out; see GrenadeAlert().
 */
void GrenadeExplode(void)
{
	GrenadeDetonate(true);
}

void GrenadeTouch(void)
{
	if (other == PROG_TO_EDICT(self->s.v.owner))
	{
		return;		// don't explode on owner
	}

	// can't touch/damage others in race
	if (isRACE() && (other->ct == ctPlayer) && (other != PROG_TO_EDICT(self->s.v.owner)))
	{
		return;
	}

	if (other->s.v.takedamage)
	{
		if (other->ct == ctPlayer)
		{
			WS_Mark(PROG_TO_EDICT(self->s.v.owner), wpGL);
			PROG_TO_EDICT(self->s.v.owner)->ps.wpn[wpGL].hits++;
		}
	}

	if (other->s.v.takedamage == DAMAGE_AIM)
	{
		GrenadeDetonate(false);

		return;
	}

	sound(self, CHAN_WEAPON, "weapons/bounce.wav", 1, ATTN_NORM);	// bounce sound
	if ((self->s.v.velocity[0] == 0) && (self->s.v.velocity[1] == 0) && (self->s.v.velocity[2] == 0))
	{
		VectorClear(self->s.v.avelocity);
	}
}

/*
 ================
 W_FireGrenade
 ================
 */
void W_FireGrenade(void)
{
	float r1 = crandom(), r2 = crandom();
	vec3_t ang;
	WS_Mark(self, wpGL);

	self->ps.wpn[wpGL].attacks++;

	if (match_in_progress == 2)
	{
		if (isCA())
		{
			self->s.v.currentammo = self->ca_ammo_grenades = self->ca_ammo_grenades - 1;

			if (!self->ca_ammo_grenades)
			{
				self->s.v.items -= IT_GRENADE_LAUNCHER;
			}
			
			AmmoUsed(self);
		}		
		else if ((deathmatch != 4) && !k_bloodfest)
		{
			self->s.v.currentammo = self->s.v.ammo_rockets = self->s.v.ammo_rockets - 1;
			AmmoUsed(self);
		}
	}

	sound(self, CHAN_WEAPON, "weapons/grenade.wav", 1, ATTN_NORM);

	SendWeaponKick(SVC_SMALLKICK);

	newmis = spawn();
	g_globalvars.newmis = EDICT_TO_PROG(newmis);
	newmis->voided = 0;
	newmis->s.v.owner = EDICT_TO_PROG(self);
	newmis->s.v.movetype = MOVETYPE_BOUNCE;
	newmis->isMissile = true;
	newmis->s.v.solid = SOLID_BBOX;
	newmis->classname = "grenade";

// set newmis speed     

	VectorCopy(self->s.v.v_angle, ang);

	// limit pitch in case the server allows pitch angles < -70,
	// so that grenades still go straight up and not behind
	if (ang[PITCH] < -70)
	{
		ang[PITCH] = -70;
	}

	trap_makevectors(ang);

	// Yawnmode: disable randomness in grenade aim
	// - Molgrum
	if (k_yawnmode)
	{
		r1 = r2 = 0;
	}

	newmis->s.v.velocity[0] = g_globalvars.v_forward[0] * 600 + g_globalvars.v_up[0] * 200
			+ r1 * g_globalvars.v_right[0] * 10 + r2 * g_globalvars.v_up[0] * 10;
	newmis->s.v.velocity[1] = g_globalvars.v_forward[1] * 600 + g_globalvars.v_up[1] * 200
			+ r1 * g_globalvars.v_right[1] * 10 + r2 * g_globalvars.v_up[1] * 10;
	newmis->s.v.velocity[2] = g_globalvars.v_forward[2] * 600 + g_globalvars.v_up[2] * 200
			+ r1 * g_globalvars.v_right[2] * 10 + r2 * g_globalvars.v_up[0] * 10;

	SetVector(newmis->s.v.avelocity, 300, 300, 300);
// newmis.avelocity = '300 300 300';

	vectoangles(newmis->s.v.velocity, newmis->s.v.angles);

	newmis->touch = (func_t) GrenadeTouch;
	newmis->s.v.nextthink = g_globalvars.time + 2.5;
	newmis->think = (func_t) GrenadeExplode;

	if ((deathmatch == 4) && cvar("k_dmm4_gren_mode"))
	{
		newmis->think = (func_t) SUB_Remove;
	}

	setmodel(newmis, "progs/grenade.mdl");
	setsize(newmis, 0, 0, 0, 0, 0, 0);
	setorigin(newmis, PASSVEC3(self->s.v.origin));
	VectorCopy(newmis->s.v.origin, newmis->pos1);

	// the clock the owner's splash from its fuse is timed from, as a rocket's is
	newmis->fire_clock = self->client_time;

	antilag_lagmove_all_proj_bounce(self, newmis);
	ScheduleProjectileSendIfLive(newmis);

#ifdef BOT_SUPPORT
	if (ProjectileIsLive(newmis))
	{
		BotsGrenadeSpawned(newmis);
	}
#endif

	// The catch-up already advanced the grenade through its first frame.
	if (antilag_projectile_cap_ms())
	{
		g_globalvars.newmis = EDICT_TO_PROG(world);
		newmis = world;
	}
}

//=============================================================================

void spike_touch(void);

/*
 ===============
 launch_spike

 Used for both the player and the traps
 ===============
 */

void launch_spike(vec3_t org, vec3_t dir)
{
	newmis = spawn();
	g_globalvars.newmis = EDICT_TO_PROG(newmis);
	newmis->voided = 0;
	newmis->s.v.owner = EDICT_TO_PROG(self);
	newmis->s.v.movetype = MOVETYPE_FLYMISSILE;
	newmis->isMissile = true;
	newmis->s.v.solid = (isRACE() ? SOLID_TRIGGER : SOLID_BBOX);

	newmis->touch = (func_t) spike_touch;
	newmis->classname = "spike";
	newmis->think = (func_t) SUB_Remove;
	newmis->s.v.nextthink = g_globalvars.time + 6;
	setmodel(newmis, "progs/spike.mdl");
	setsize(newmis, 0, 0, 0, 0, 0, 0);
	setorigin(newmis, PASSVEC3(org));
	VectorCopy(newmis->s.v.origin, newmis->pos1);

	// Yawnmode: spikes velocity is 1800 instead of 1000
	// - Molgrum
	VectorScale(dir, (k_yawnmode ? 1800 : 1000), newmis->s.v.velocity);

	vectoangles(newmis->s.v.velocity, newmis->s.v.angles);
}

static qbool race_ignore_spike(gedict_t *self, gedict_t *other)
{
	// we're not racing, treat as normal
	if (!isRACE())
	{
		return false;
	}

	// everything collides with walls
	if (other == world)
	{
		return false;
	}

	// they only collide with players
	if (other->ct != ctPlayer)
	{
		return true;
	}

	// player fired it?  ignore
	return PROG_TO_EDICT(self->s.v.owner)->ct == ctPlayer;
}

void spike_touch(void)
{
	if (other == PROG_TO_EDICT(self->s.v.owner))
	{
		return;
	}

	if (race_ignore_spike(self, other))
	{
		return;
	}

	if (self->voided)
	{
		return;
	}

	self->voided = 1;

	if (other->s.v.solid == SOLID_TRIGGER)
	{
		G_bprint(2, "Trigger field, do nothing (%s)\n", other->netname);

		return;		// trigger field, do nothing
	}

	if (trap_pointcontents(PASSVEC3(self->s.v.origin)) == CONTENT_SKY)
	{
		ent_remove(self);

		return;
	}

	FixQuad(PROG_TO_EDICT(self->s.v.owner));

// hit something that bleeds
	if (other->s.v.takedamage)
	{
		if (other->ct == ctPlayer)
		{
			WS_Mark(PROG_TO_EDICT(self->s.v.owner), wpNG);
			PROG_TO_EDICT(self->s.v.owner)->ps.wpn[wpNG].hits++;
		}

		spawn_touchblood(1);
		other->deathtype = dtNG;
		T_Damage(other, self, PROG_TO_EDICT(self->s.v.owner), 9);
	}
	else
	{
		WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
		if (!strcmp(self->classname, "wizspike"))
		{
			WriteByte( MSG_MULTICAST, TE_WIZSPIKE);
		}
		else if (!strcmp(self->classname, "knightspike"))
		{
			WriteByte( MSG_MULTICAST, TE_KNIGHTSPIKE);
		}
		else
		{
			WriteByte( MSG_MULTICAST, TE_SPIKE);
		}

		WriteCoord( MSG_MULTICAST, self->s.v.origin[0]);
		WriteCoord( MSG_MULTICAST, self->s.v.origin[1]);
		WriteCoord( MSG_MULTICAST, self->s.v.origin[2]);
		trap_multicast(PASSVEC3(self->s.v.origin), MULTICAST_PHS);
	}

	ent_remove(self);
}

void superspike_touch(void)
{
	if (other == PROG_TO_EDICT(self->s.v.owner))
	{
		return;
	}

	if (race_ignore_spike(self, other))
	{
		return;
	}

	if (self->voided)
	{
		return;
	}

	self->voided = 1;

	if (other->s.v.solid == SOLID_TRIGGER)
	{
		return;		// trigger field, do nothing
	}

	if (trap_pointcontents(PASSVEC3(self->s.v.origin)) == CONTENT_SKY)
	{
		ent_remove(self);

		return;
	}

	FixQuad(PROG_TO_EDICT(self->s.v.owner));

// hit something that bleeds
	if (other->s.v.takedamage)
	{
		if (other->ct == ctPlayer)
		{
			WS_Mark(PROG_TO_EDICT(self->s.v.owner), wpSNG);
			PROG_TO_EDICT(self->s.v.owner)->ps.wpn[wpSNG].hits++;
		}

		spawn_touchblood(2);
		other->deathtype = dtSNG;
		T_Damage(other, self, PROG_TO_EDICT(self->s.v.owner), (k_yawnmode ? 16 : 18));
	}
	else
	{
		WriteByte( MSG_MULTICAST, SVC_TEMPENTITY);
		WriteByte( MSG_MULTICAST, TE_SUPERSPIKE);
		WriteCoord( MSG_MULTICAST, self->s.v.origin[0]);
		WriteCoord( MSG_MULTICAST, self->s.v.origin[1]);
		WriteCoord( MSG_MULTICAST, self->s.v.origin[2]);
		trap_multicast(PASSVEC3(self->s.v.origin), MULTICAST_PHS);
	}

	ent_remove(self);
}

void W_FireSuperSpikes(void)
{
	vec3_t dir, tmp;

	WS_Mark(self, wpSNG);

	self->ps.wpn[wpSNG].attacks++;

	sound(self, CHAN_WEAPON, "weapons/spike2.wav", 1, ATTN_NORM);
	self->attack_finished = WeaponTime(self->client_time) + 0.2;

	if (match_in_progress == 2)
	{
		if ((deathmatch != 4) && !k_bloodfest)
		{
			self->s.v.currentammo = self->s.v.ammo_nails = self->s.v.ammo_nails - 2;
			AmmoUsed(self);
		}
	}

	aim(dir);		//dir = aim (self, 1000);

	VectorCopy(self->s.v.origin, tmp);
	tmp[2] += 16;
	launch_spike(tmp, dir);
	newmis->touch = (func_t) superspike_touch;
	setmodel(newmis, "progs/s_spike.mdl");
	setsize(newmis, 0, 0, 0, 0, 0, 0);
	SendWeaponKick(SVC_SMALLKICK);

	antilag_lagmove_all_proj(self, newmis);
	ScheduleProjectileSendIfLive(newmis);

	if (antilag_projectile_cap_ms())
	{
		g_globalvars.newmis = EDICT_TO_PROG(world);
		newmis = world;
	}
}

void W_FireSpikes(float ox)
{
	vec3_t dir, tmp;

	// Yawnmode: ignores alternating nails effect in nailgun
	// - Molgrum
	if (k_yawnmode)
	{
		ox = 0;
	}

	trap_makevectors(self->s.v.v_angle);

	if (match_in_progress != 1)
	{
		if ((self->s.v.ammo_nails >= 2) && (self->s.v.weapon == IT_SUPER_NAILGUN))
		{
			W_FireSuperSpikes();

			return;
		}
	}

	if ((self->s.v.ammo_nails < 1) || (match_in_progress == 1))
	{
		self->s.v.weapon = W_BestWeapon();
		W_SetCurrentAmmo();

		return;
	}

	WS_Mark(self, wpNG);

	self->ps.wpn[wpNG].attacks++;

	sound(self, CHAN_WEAPON, "weapons/rocket1i.wav", 1, ATTN_NORM);
	self->attack_finished = WeaponTime(self->client_time) + 0.2;

	if (match_in_progress == 2)
	{
		if ((deathmatch != 4) && !k_bloodfest)
		{
			self->s.v.currentammo = self->s.v.ammo_nails = self->s.v.ammo_nails - 1;
			AmmoUsed(self);
		}
	}

	aim(dir);		// dir = aim (self, 1000);
	VectorScale(g_globalvars.v_right, ox, tmp);
	VectorAdd(tmp, self->s.v.origin, tmp);
	tmp[2] += 16;
	launch_spike(tmp, dir);

	SendWeaponKick(SVC_SMALLKICK);

	antilag_lagmove_all_proj(self, newmis);
	ScheduleProjectileSendIfLive(newmis);

	if (antilag_projectile_cap_ms())
	{
		g_globalvars.newmis = EDICT_TO_PROG(world);
		newmis = world;
	}
}

/*
 ===============================================================================

 PLAYER WEAPON USE

 ===============================================================================
 */

void W_SetCurrentAmmo(void)
{
	qbool need_fix = false;
	int items;
	float old_currentammo = self->s.v.currentammo;

// { get out of any weapon firing states

	if ((self->think == (func_t)player_stand1) || (self->think == (func_t)player_run))
	{
		if ((self->s.v.weapon == IT_AXE) || (self->s.v.weapon == IT_HOOK))
		{
			if (self->s.v.velocity[0] || self->s.v.velocity[1])
			{
				// run
				if ((self->s.v.frame < 0) || (self->s.v.frame > 5))
				{
					need_fix = true; // wrong axe run frame
				}
			}
			else
			{
				// stand
				if ((self->s.v.frame < 17) || (self->s.v.frame > 28))
				{
					need_fix = true; // wrong axe stand frame
				}
			}
		}
		else
		{
			if (self->s.v.velocity[0] || self->s.v.velocity[1])
			{
				// run
				if ((self->s.v.frame < 6) || (self->s.v.frame > 11))
				{
					need_fix = true; // wrong non axe run frame
				}
			}
			else
			{
				// stand
				if ((self->s.v.frame < 12) || (self->s.v.frame > 16))
				{
					need_fix = true; // wrong non axe stand frame
				}
			}
		}
	}
	else
	{
		need_fix = true; // hm, set proper ->think
	}

	if (need_fix)
	{
		// may change ->s.v.frame
		self->walkframe = 0;
		player_run();
	}
	else
	{
		// does't change ->s.v.frame and ->walkframe, so we does't break current animation sequence on weapon change
		self->s.v.nextthink = g_globalvars.time + 0.1;
		self->s.v.weaponframe = 0;
	}

// }

	items = self->s.v.items;
	items -= items & ( IT_SHELLS | IT_NAILS | IT_ROCKETS | IT_CELLS);
	switch ((int)self->s.v.weapon)
	{
		case IT_AXE:
			self->s.v.currentammo = 0;
			self->weaponmodel = "progs/v_axe.mdl";
			self->weapon_index = 1;
			self->s.v.weaponframe = 0;
			if (vw_enabled)
			{
				self->vw_index = 1;
			}

			break;

		case IT_SHOTGUN:
			self->s.v.currentammo = self->s.v.ammo_shells;
			if (cvar("k_instagib_custom_models") && cvar("k_instagib"))
			{
				self->weaponmodel = "progs/v_coil.mdl";
			}
			else
			{
				self->weaponmodel = "progs/v_shot.mdl";
			}

			self->weapon_index = 2;
			self->s.v.weaponframe = 0;
			items |= IT_SHELLS;
			if (vw_enabled)
			{
				self->vw_index = 2;
			}

			break;

		case IT_SUPER_SHOTGUN:
			self->s.v.currentammo = self->s.v.ammo_shells;
			self->weaponmodel = "progs/v_shot2.mdl";
			self->weapon_index = 3;
			self->s.v.weaponframe = 0;
			items |= IT_SHELLS;
			if (vw_enabled)
			{
				self->vw_index = 3;
			}

			break;

		case IT_NAILGUN:
			self->s.v.currentammo = self->s.v.ammo_nails;
			self->weaponmodel = "progs/v_nail.mdl";
			self->weapon_index = 4;
			self->s.v.weaponframe = 0;
			items |= IT_NAILS;
			if (vw_enabled)
			{
				self->vw_index = 4;
			}

			break;

		case IT_SUPER_NAILGUN:
			self->s.v.currentammo = self->s.v.ammo_nails;
			self->weaponmodel = "progs/v_nail2.mdl";
			self->weapon_index = 5;
			self->s.v.weaponframe = 0;
			items |= IT_NAILS;
			if (vw_enabled)
			{
				self->vw_index = 5;
			}

			break;

		case IT_GRENADE_LAUNCHER:
			if (isCA())
			{
				self->s.v.currentammo = self->ca_ammo_grenades;
			}
			else
			{
				self->s.v.currentammo = self->s.v.ammo_rockets;
			}
			self->weaponmodel = "progs/v_rock.mdl";
			self->weapon_index = 6;
			self->s.v.weaponframe = 0;
			items |= IT_ROCKETS;
			if (vw_enabled)
			{
				self->vw_index = 6;
			}

			break;

		case IT_ROCKET_LAUNCHER:
			self->s.v.currentammo = self->s.v.ammo_rockets;
			self->weaponmodel = "progs/v_rock2.mdl";
			self->weapon_index = 7;
			self->s.v.weaponframe = 0;
			items |= IT_ROCKETS;
			if (vw_enabled)
			{
				self->vw_index = 7;
			}

			break;

		case IT_LIGHTNING:
			self->s.v.currentammo = self->s.v.ammo_cells;
			self->weaponmodel = "progs/v_light.mdl";
			self->weapon_index = 8;
			self->s.v.weaponframe = 0;
			items |= IT_CELLS;
			if (vw_enabled)
			{
				self->vw_index = 8;
			}

			break;

		case IT_HOOK:
			self->s.v.currentammo = 0;
			if (k_ctf_custom_models)
			{
				self->weaponmodel = "progs/v_star.mdl";
			}
			else
			{
				self->weaponmodel = "progs/v_axe.mdl";
			}

			self->weapon_index = 9;
			self->s.v.weaponframe = 0;
			if (vw_enabled)
			{
				self->vw_index = 1;
			}

			break;

		default:
			self->s.v.currentammo = 0;
			self->weaponmodel = "";
			self->weapon_index = 0;
			self->s.v.weaponframe = 0;
			self->vw_index = 0;
			break;
	}

	if (!vw_enabled || self->invisible_finished)
	{
		self->vw_index = 0;
	}

	if (match_in_progress != 2)
	{
		if (old_currentammo)
		{
			self->s.v.currentammo = old_currentammo;
		}
		else
		{
			self->s.v.currentammo = 1000;
		}
	}

	self->s.v.items = items;
}

float W_BestWeapon(void)
{
	int it = self->s.v.items;
	char *w_rank = ezinfokey(self, "w_rank");

	if (!strnull(w_rank))
	{
		while (*w_rank)
		{
			int weapon = (*w_rank - '0');

			if ((weapon == 8) && (it & IT_LIGHTNING) && (self->s.v.ammo_cells >= 1))
			{
				return IT_LIGHTNING;
			}

			if ((weapon == 7) && (it & IT_ROCKET_LAUNCHER) && (self->s.v.ammo_rockets >= 1))
			{
				return IT_ROCKET_LAUNCHER;
			}

			if ((weapon == 6) && (it & IT_GRENADE_LAUNCHER) && (self->s.v.ammo_rockets >= 1))
			{
				return IT_GRENADE_LAUNCHER;
			}

			if ((weapon == 5) && (it & IT_SUPER_NAILGUN) && (self->s.v.ammo_nails >= 2))
			{
				return IT_SUPER_NAILGUN;
			}

			if ((weapon == 4) && (it & IT_NAILGUN) && (self->s.v.ammo_nails >= 1))
			{
				return IT_NAILGUN;
			}

			if ((weapon == 3) && (it & IT_SUPER_SHOTGUN) && (self->s.v.ammo_shells >= 2))
			{
				return IT_SUPER_SHOTGUN;
			}

			if ((weapon == 2) && (it & IT_SHOTGUN) && (self->s.v.ammo_shells >= 1))
			{
				return IT_SHOTGUN;
			}

			if ((weapon == 1) && (it & IT_AXE))
			{
				return IT_AXE;
			}

			++w_rank;
		}

		if (it & IT_AXE)
		{
			return IT_AXE;
		}

		return 0;
	}

	// Standard behaviour
	if ((self->s.v.waterlevel <= 1) && (self->s.v.ammo_cells >= 1) && (it & IT_LIGHTNING))
	{
		return IT_LIGHTNING;
	}
	else if ((self->s.v.ammo_nails >= 2) && (it & IT_SUPER_NAILGUN))
	{
		return IT_SUPER_NAILGUN;
	}
	else if ((self->s.v.ammo_shells >= 2) && (it & IT_SUPER_SHOTGUN))
	{
		return IT_SUPER_SHOTGUN;
	}
	else if ((self->s.v.ammo_nails >= 1) && (it & IT_NAILGUN))
	{
		return IT_NAILGUN;
	}
	else if ((self->s.v.ammo_shells >= 1) && (it & IT_SHOTGUN))
	{
		return IT_SHOTGUN;
	}

	/*
	 if(self.ammo_rockets >= 1 && (it & IT_ROCKET_LAUNCHER) )
	 return IT_ROCKET_LAUNCHER;
	 else if(self.ammo_rockets >= 1 && (it & IT_GRENADE_LAUNCHER) )
	 return IT_GRENADE_LAUNCHER;

	 */

	return ((it & IT_AXE) ? IT_AXE : 0);
}

/*
 * The weapon_index of what W_BestWeapon() will find once the weapon in hand has
 * run dry, and with it all that fires the same ammo. It is for a client that
 * predicts the change, which can not tell by itself: nobody is sent w_rank.
 * With the default order the lightning gun wins only outside deep water.
 * Send the alternative and let the replay decide where the player is then.
 */
int W_NextWeapon(gedict_t *p, int *predflags)
{
	gedict_t *oself = self;
	float items = p->s.v.items;
	int gone, best, index;

	switch ((int)p->s.v.weapon)
	{
		case IT_SHOTGUN:
		case IT_SUPER_SHOTGUN:
			gone = IT_SHOTGUN | IT_SUPER_SHOTGUN;
			break;

		case IT_NAILGUN:
		case IT_SUPER_NAILGUN:
			gone = IT_NAILGUN | IT_SUPER_NAILGUN;
			break;

		case IT_GRENADE_LAUNCHER:
		case IT_ROCKET_LAUNCHER:
			gone = IT_GRENADE_LAUNCHER | IT_ROCKET_LAUNCHER;
			if (isCA() && (p->s.v.weapon == IT_GRENADE_LAUNCHER))
			{
				gone = IT_GRENADE_LAUNCHER; // the rockets are counted apart
			}

			break;

		case IT_LIGHTNING:
			gone = IT_LIGHTNING;
			break;

		default:
			return 0;
	}

	if (!(gone & IT_LIGHTNING) && ((int)items & IT_LIGHTNING)
			&& p->s.v.ammo_cells >= 1 && strnull(ezinfokey(p, "w_rank")))
	{
		*predflags |= PRDFL_AUTO_LG;
		gone |= IT_LIGHTNING;
	}

	self = p;
	self->s.v.items = (int)items & ~gone;
	best = W_BestWeapon();
	self->s.v.items = items;
	self = oself;

	if (!best || (best == IT_AXE))
	{
		return best ? 1 : 0;
	}

	// the others are bits 0 to 6, and numbered from 2
	for (index = 2; best > 1; best >>= 1)
	{
		index++;
	}

	return index;
}

int W_CheckNoAmmo(void)
{
	if (self->s.v.currentammo > 0)
	{
		return true;
	}

	if ((self->s.v.weapon == IT_AXE) || (self->s.v.weapon == IT_HOOK))
	{
		return true;
	}

	self->s.v.weapon = W_BestWeapon();

	W_SetCurrentAmmo();

//	drop the weapon down
	return false;
}

/*
 * Which of the four swing animations an axe attack at this time shows.
 *
 * A predicting client has to reach the same answer, so this is a hash of the
 * player's weapon clock and not a random number. It sticks to arithmetic that
 * QuakeC can reproduce with floats alone: one single-precision multiply, then
 * shifts and a mask on a whole number. qcsrc/weapon_state.qc has the other
 * copy.
 */
static int W_AxeSwing(float client_time)
{
	// volatile, so that the product is rounded to a float before it is
	// truncated, also on a build that keeps intermediates in wider registers
	volatile float scaled = client_time * 1000.0f;
	int ms = (int)scaled;

	return (ms + (ms >> 2) + (ms >> 5) + (ms >> 9)) & 3;
}

/*
 * The time a player's weapon goes by. With KTX's own antilag that is their own
 * clock, client_time, which only their commands move on and which their client
 * can follow. Otherwise it is the server's time.
 */
float WeaponTime(float command_time)
{
	return IsAntilag1() ? command_time : g_globalvars.time;
}

/*
 ============
 W_Attack

 An attack impulse can be triggered now
 ============
 */
void W_Attack(void)
{
	float weapon_time;

	if (!W_CheckNoAmmo())
	{
		return;
	}

	weapon_time = WeaponTime(self->client_time);
	self->lastwepfired = self->s.v.weapon;

	trap_makevectors(self->s.v.v_angle);	// calculate forward angle for velocity
	self->show_hostile = g_globalvars.time + 1;	// wake monsters up

	switch ((int)self->s.v.weapon)
	{
		case IT_AXE:
			if (self->ctf_flag & CTF_RUNE_HST)
			{
				self->attack_finished = weapon_time + 0.5
						- (cvar("k_ctf_rune_power_hst") / 10);
				HasteSound(self);
			}
			else
			{
				self->attack_finished = weapon_time + 0.5;
			}

			// crt - no axe sound for spec
			if (!isRA() || (isWinner(self) || isLoser(self)))
			{
				sound(self, CHAN_WEAPON, "weapons/ax1.wav", 1, ATTN_NORM);
			}

			switch (W_AxeSwing(weapon_time))
			{
				case 0:
					player_axe1();
					break;

				case 1:
					player_axeb1();
					break;

				case 2:
					player_axec1();
					break;

				default:
					player_axed1();
					break;
			}

			break;

		case IT_SHOTGUN:
			player_shot1();
			if (self->ctf_flag & CTF_RUNE_HST)
			{
				self->attack_finished = weapon_time + 0.5
						- (cvar("k_ctf_rune_power_hst") / 10);
				HasteSound(self);
			}
			else
			{
				if (cvar("k_instagib") == 1)
				{
					self->attack_finished = weapon_time + 1.2;
				}
				else if (cvar("k_instagib") == 2)
				{
					self->attack_finished = weapon_time + 0.7;
				}
				else
				{
					self->attack_finished = weapon_time + 0.5;
				}
			}

			W_FireShotgun();
			break;

		case IT_SUPER_SHOTGUN:
			player_shot1();
			if (self->ctf_flag & CTF_RUNE_HST)
			{
				self->attack_finished = weapon_time + 0.5
						- (cvar("k_ctf_rune_power_hst") / 20);
				HasteSound(self);
			}
			else
			{
				self->attack_finished = weapon_time + (k_yawnmode ? 0.8 : 0.7);
			}

			W_FireSuperShotgun();
			break;

		case IT_NAILGUN:
			if (!IsAntilag1())
				self->s.v.ltime = g_globalvars.time;
			player_nail1();
			break;

		case IT_SUPER_NAILGUN:
			if (!IsAntilag1())
				self->s.v.ltime = g_globalvars.time;
			player_nail1();
			break;

		case IT_GRENADE_LAUNCHER:
			player_rocket1();
			if (self->ctf_flag & CTF_RUNE_HST)
			{
				self->attack_finished = weapon_time + 0.5
						- (cvar("k_ctf_rune_power_hst") / 10);
				HasteSound(self);
			}
			else
			{
				self->attack_finished = weapon_time + 0.6;
			}

			W_FireGrenade();
			break;

		case IT_ROCKET_LAUNCHER:
			player_rocket1();
			if (self->ctf_flag & CTF_RUNE_HST)
			{
				self->attack_finished = weapon_time + 0.5
						- (cvar("k_ctf_rune_power_hst") / 20);
				HasteSound(self);
			}
			else
			{
				self->attack_finished = weapon_time + 0.8;
			}

			W_FireRocket();
			break;

		case IT_LIGHTNING:
			self->attack_finished = weapon_time + 0.1;
			sound(self, CHAN_AUTO, "weapons/lstart.wav", 1, ATTN_NORM);
			if (!IsAntilag1())
				self->s.v.ltime = g_globalvars.time;
			player_light1();
			break;

		case IT_HOOK:
			if (self->hook_out)
			{
				player_chain3();
			}
			else
			{
				player_chain1();
			}

			self->attack_finished = weapon_time + 0.1;
			break;
	}
}

qbool W_CanSwitch(int wp, qbool warn)
{
	int it, am, fl = 0;

	it = self->s.v.items;
	am = 0;

	switch (wp)
	{
		case 1:
			fl = IT_AXE;
			break;

		case 2:
			fl = IT_SHOTGUN;
			if (self->s.v.ammo_shells < 1)
			{
				am = 1;
			}

			break;

		case 3:
			fl = IT_SUPER_SHOTGUN;
			if (self->s.v.ammo_shells < 2)
			{
				am = 1;
			}

			break;

		case 4:
			fl = IT_NAILGUN;
			if (self->s.v.ammo_nails < 1)
			{
				am = 1;
			}

			break;

		case 5:
			fl = IT_SUPER_NAILGUN;
			if (self->s.v.ammo_nails < 2)
			{
				am = 1;
			}

			break;

		case 6:
			fl = IT_GRENADE_LAUNCHER;
			if (self->s.v.ammo_rockets < 1)
			{
				am = 1;
			}

			break;

		case 7:
			fl = IT_ROCKET_LAUNCHER;
			if (self->s.v.ammo_rockets < 1)
			{
				am = 1;
			}

			break;

		case 8:
			fl = IT_LIGHTNING;
			if (self->s.v.ammo_cells < 1)
			{
				am = 1;
			}

			break;

		case 22:
			fl = IT_HOOK;
			break;

		default:
			break;
	}

	if (!(it & fl) && !self->race_chasecam)
	{
		// don't have the weapon or the ammo
		if (warn)
		{
			G_sprint(self, PRINT_HIGH, "no weapon\n");
		}

		return false;
	}

	if (am && !self->race_chasecam)
	{
		// don't have the ammo
		if (warn)
		{
			G_sprint(self, PRINT_HIGH, "not enough ammo\n");
		}

		return false;
	}

	return true;
}

/*
 ============
 W_ChangeWeapon

 ============
 */
qbool W_ChangeWeapon(int wp)
{
	int it, am, fl = 0;

	if ((WeaponTime(self->client_time) < self->attack_finished) && wp != 22)
	{
		return false;
	}

	it = self->s.v.items;
	am = 0;

	switch (wp)
	{
		case 1:
			// ctf shortcut for newbs: selecting axe when you already have it switches to grapple
			if (isCTF() && (self->s.v.weapon == IT_AXE) && cvar("k_ctf_hook"))
			{
				fl = IT_HOOK;
			}
			else
			{
				fl = IT_AXE;
			}

			break;

		case 2:
			fl = IT_SHOTGUN;
			if (self->s.v.ammo_shells < 1)
			{
				am = 1;
			}

			break;

		case 3:
			fl = IT_SUPER_SHOTGUN;
			if (self->s.v.ammo_shells < 2)
			{
				am = 1;
			}

			break;

		case 4:
			fl = IT_NAILGUN;
			if (self->s.v.ammo_nails < 1)
			{
				am = 1;
			}

			break;

		case 5:
			fl = IT_SUPER_NAILGUN;
			if (self->s.v.ammo_nails < 2)
			{
				am = 1;
			}

			break;

		case 6:
			fl = IT_GRENADE_LAUNCHER;
			if (self->s.v.ammo_rockets < 1)
			{
				am = 1;
			}

			break;

		case 7:
			fl = IT_ROCKET_LAUNCHER;
			if (self->s.v.ammo_rockets < 1)
			{
				am = 1;
			}

			break;

		case 8:
			fl = IT_LIGHTNING;
			if (self->s.v.ammo_cells < 1)
			{
				am = 1;
			}

			break;

		case 22:
			fl = IT_HOOK;
			if (self->s.v.weapon != IT_HOOK)
			{
				if (self->hook_out)
				{
					GrappleReset(self->hook);
				}

				self->hook_out = false;
				self->on_hook = false;
			}

			break;

		default:
			break;
	}

	if (!(it & fl) && !self->race_chasecam) // don't have the weapon
	{
		G_sprint(self, PRINT_HIGH, "no weapon\n");
	}
	else if (am && !self->race_chasecam) // don't have the ammo
	{
		G_sprint(self, PRINT_HIGH, "not enough ammo\n");
	}
	else
	{
		//
		// set weapon, set ammo
		//
		self->s.v.weapon = fl;
		W_SetCurrentAmmo();
	}

	return true;
}

/*
 ============
 CycleWeaponCommand

 Go to the next weapon with ammo
 ============
 */
qbool CycleWeaponCommand(void)
{
	int i, it, am;

	if (WeaponTime(self->client_time) < self->attack_finished)
	{
		return false;
	}

	it = self->s.v.items;

	for (i = 0; i < 20; i++) // qqshka, 20 is just from head, but prevent infinite loop
	{
		am = 0;
		switch ((int)self->s.v.weapon)
		{
			case IT_LIGHTNING:
				self->s.v.weapon = IT_AXE;
				break;

			case IT_AXE:
				self->s.v.weapon = IT_HOOK;
				break;

			case IT_HOOK:
				self->s.v.weapon = IT_SHOTGUN;
				if (self->s.v.ammo_shells < 1)
				{
					am = 1;
				}
				break;

			case IT_SHOTGUN:
				self->s.v.weapon = IT_SUPER_SHOTGUN;
				if (self->s.v.ammo_shells < 2)
				{
					am = 1;
				}
				break;

			case IT_SUPER_SHOTGUN:
				self->s.v.weapon = IT_NAILGUN;
				if (self->s.v.ammo_nails < 1)
				{
					am = 1;
				}
				break;

			case IT_NAILGUN:
				self->s.v.weapon = IT_SUPER_NAILGUN;
				if (self->s.v.ammo_nails < 2)
				{
					am = 1;
				}
				break;

			case IT_SUPER_NAILGUN:
				self->s.v.weapon = IT_GRENADE_LAUNCHER;
				if (self->s.v.ammo_rockets < 1)
				{
					am = 1;
				}
				break;

			case IT_GRENADE_LAUNCHER:
				self->s.v.weapon = IT_ROCKET_LAUNCHER;
				if (self->s.v.ammo_rockets < 1)
				{
					am = 1;
				}
				break;

			case IT_ROCKET_LAUNCHER:
				self->s.v.weapon = IT_LIGHTNING;
				if (self->s.v.ammo_cells < 1)
				{
					am = 1;
				}
				break;
		}

		if ((it & (int)self->s.v.weapon) && (am == 0))
		{
			W_SetCurrentAmmo();

			return true;
		}
	}

	return true;
}

/*
 ============
 CycleWeaponReverseCommand

 Go to the prev weapon with ammo
 ============
 */
qbool CycleWeaponReverseCommand(void)
{
	int i, it, am;

	if (WeaponTime(self->client_time) < self->attack_finished)
	{
		return false;
	}

	it = self->s.v.items;

	for (i = 0; i < 20; i++) // qqshka, 20 is just from head, but prevent infinite loop
	{
		am = 0;
		switch ((int)self->s.v.weapon)
		{
			case IT_LIGHTNING:
				self->s.v.weapon = IT_ROCKET_LAUNCHER;
				if (self->s.v.ammo_rockets < 1)
				{
					am = 1;
				}

				break;

			case IT_ROCKET_LAUNCHER:
				self->s.v.weapon = IT_GRENADE_LAUNCHER;
				if (self->s.v.ammo_rockets < 1)
				{
					am = 1;
				}

				break;

			case IT_GRENADE_LAUNCHER:
				self->s.v.weapon = IT_SUPER_NAILGUN;
				if (self->s.v.ammo_nails < 2)
				{
					am = 1;
				}

				break;

			case IT_SUPER_NAILGUN:
				self->s.v.weapon = IT_NAILGUN;
				if (self->s.v.ammo_nails < 1)
				{
					am = 1;
				}

				break;

			case IT_NAILGUN:
				self->s.v.weapon = IT_SUPER_SHOTGUN;
				if (self->s.v.ammo_shells < 2)
				{
					am = 1;
				}

				break;

			case IT_SUPER_SHOTGUN:
				self->s.v.weapon = IT_SHOTGUN;
				if (self->s.v.ammo_shells < 1)
				{
					am = 1;
				}

				break;

			case IT_SHOTGUN:
				self->s.v.weapon = IT_HOOK;
				break;

			case IT_HOOK:
				self->s.v.weapon = IT_AXE;
				break;

			case IT_AXE:
				self->s.v.weapon = IT_LIGHTNING;
				if (self->s.v.ammo_cells < 1)
				{
					am = 1;
				}

				break;
		}

		if ((it & (int)self->s.v.weapon) && (am == 0))
		{
			W_SetCurrentAmmo();

			return true;
		}
	}

	return true;
}

void kfjump(void);
void krjump(void);

int CaptainImpulses(void)
{
	if (k_captains != 2)
	{
		return 2; // s: return 2 if nothing interesting
	}

	// ok - below possible captain stuff

	if ((self->s.v.impulse > MAX_CLIENTS) || !capt_num(self))
	{
		return 0; // s: return 0 if captain mode is set and no captain things were entered
	}

	return 1; // s: return 1 if it's a player picker impulse
}

/*
 ============
 ImpulseCommands

 ============
 */

void ImpulseCommands(void)
{
	qbool clear = true;
	int capt, impulse = self->s.v.impulse;

	if (self->ct != ctPlayer)
	{
		self->s.v.impulse = impulse = 0;
	}

	if (!impulse)
	{
		return;
	}

	capt = CaptainImpulses();

	if (!capt)
	{
		; // empty
	}
	else if (capt == 1)
	{
		CaptainPickPlayer();
	}
	else if (self->k_adminc && (impulse >= 1) && (impulse <= 9))
	{
		AdminImpBot();
	}
	else if (((impulse >= 1) && (impulse <= 8)) || (impulse == 22))
	{
		clear = W_ChangeWeapon(impulse);
	}
	else if (impulse == 9)
	{
		; // removed
	}
	else if (impulse == 10)
	{
		clear = CycleWeaponCommand();
	}
	else if (impulse == 11)
	{
		; // removed
	}
	else if (impulse == 12)
	{
		clear = CycleWeaponReverseCommand();
	}
	else if (impulse == 156)
	{
		kfjump();
	}
	else if (impulse == 164)
	{
		krjump();
	}

	if (clear)
	{
		self->s.v.impulse = 0;
	}
}

void can_prewar_msg(char *msg)
{
	if (g_globalvars.time > self->k_msgcount)
	{
		self->k_msgcount = g_globalvars.time + 1;

		stuffcmd(self, "bf\n");
		G_sprint(self, 2, "%s\n", msg);
	}
}

// Why the player may not fire before the match, or NULL if they may.
// If fire == false the question is about jumping.
char *prewar_denied(qbool fire)
{
	if (match_in_progress == 2)
	{
		return NULL;
	}

	switch ((int)cvar("k_prewar"))
	{
		case 1:
			break;

		case 2:
			if (!self->ready)
			{
				return fire ? "type ready to enable fire" : "type ready to enable jumps";
			}

			break;

		case 0:
		default:
			if (fire)
			{
				return "can't fire, prewar is disabled";
			}

			break;
	}

	if (fire && (k_captains == 2))
	{
		return "can't fire until in captains mode";
	}

	return NULL;
}

// if fire == false then can_prewar is called for jump
qbool can_prewar(qbool fire)
{
	char *why = prewar_denied(fire);

	if (why)
	{
		can_prewar_msg(redtext(why));
	}

	return !why;
}

/*
 ============
 W_WeaponFrame

 Called every frame so impulse events can be handled as well as possible
 ============
 */
void W_WeaponFrame(void)
{
	if (JustSpawned(self))
	{
		// Backup usercmds may carry old weapon impulses; preserve only usable selections.
		if (IsAntilag1() && ((((int)self->s.v.impulse >= 1) && ((int)self->s.v.impulse <= 8)) || (int)self->s.v.impulse == 22))
		{
			if (!W_CanSwitch((int)self->s.v.impulse, false))
			{
				self->s.v.impulse = 0;
			}
		}
		return; // discard +attack till 50 ms after respawn, like ktpro 
	}

	if (self->wreg_attack) // client simulate +attack via "cmd wreg" feature
	{
		self->s.v.button0 = true;
	}

	if (isRACE())
	{
		if ((self->ct == ctPlayer) && !self->racer && race.status)
		{
			if (self->s.v.button0)
			{
				ChasecamToggleButton();
			}
			else
			{
				self->s.v.flags = ((int)(self->s.v.flags)) | FL_ATTACKRELEASED;
			}

			return;
		}
	}

	if (isCA())
	{
		ClanArenaTrackingToggleButton();
	}

	ImpulseCommands();

	if (!race_weapon_allowed(self))
	{
		self->client_predflags = PRDFL_FORCEOFF;
		return;
	}

	if (WeaponTime(self->client_time) < self->attack_finished)
	{
		return;
	}

// check for attack

	if (self->s.v.button0 && !intermission_running)
	{
		if (!readytostart())
		{
			return;	// RA restrictions
		}

		if (!CA_can_fire(self))
		{
			return;	// CA restrictions
		}

		if ((match_in_progress == 1) || !can_prewar(true))
		{
			return;
		}

		SuperDamageSound();
		W_Attack();
	}
}

/*
 ========
 SuperDamageSound

 Plays sound if needed
 ========
 */
void SuperDamageSound(void)
{
	if (self->super_damage_finished > g_globalvars.time)
	{
		if (self->super_sound < g_globalvars.time)
		{
			self->super_sound = g_globalvars.time + 1;
			// Play 8x sound if quad + strength rune
			if (self->ctf_flag & CTF_RUNE_STR)
			{
				sound(self, CHAN_AUTO, "rune/rune22.wav", 1, ATTN_NORM);
			}
			else
			{
				sound(self, CHAN_AUTO, "items/damage3.wav", 1, ATTN_NORM);
			}
		}
	}
	else if (self->ctf_flag & CTF_RUNE_STR)
	{
		if (self->super_sound < g_globalvars.time)
		{
			self->super_sound = g_globalvars.time + 1;
			sound(self, CHAN_AUTO, "rune/rune2.wav", 1, ATTN_NORM);
		}
	}

	return;
}
