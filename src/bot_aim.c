// bot_aim.c
#ifdef BOT_SUPPORT

#include "g_local.h"

#define YAW_SNAP_THRESHOLD     4
#define PITCH_SNAP_THRESHOLD   6

#define LOOK_TRAVEL_SPEED      200
#define LOOK_EASE              12
#define LOOK_HEADING_EASE      6
#define LOOK_AHEAD             160    // look past a waypoint this close, to the next on the route

#define AIM_TURN_DAMPING       0.6
#define AIM_TURN_NEAR          10
#define AIM_TURN_NEAR_SPEED    30
#define AIM_TURN_TRACK_MAX     1000
// people flick faster to cover a corner than onto a player
#define AIM_TURN_PREDICT_SCALE 1.5

#define ATTACK_RESPAWN_TIME 3

// people already aiming where a player appears react far faster
#define PREAIM_ANGLE           15
#define PREAIM_REACTION        0.25

qbool DM6FireAtDoor(gedict_t *self, vec3_t rel_pos);
static void BotsModifyAimAtPlayerLogic(gedict_t *self);
static void BotLookAlongTravel(gedict_t *self, vec3_t rel_pos);
static void BotTurnToTarget(gedict_t *self, float max_delay, float max_speed);
static void BotPitchFromEye(gedict_t *self, vec3_t rel_pos);
static float anglefix(float angle);

static qbool BotAttackingRespawn(gedict_t *self)
{
	return self->s.v.enemy && ISDEAD(&g_edicts[self->s.v.enemy])
			&& streq(self->fb.look_object->classname, "info_player_deathmatch");
}

static void BotSetDesiredAngles(gedict_t *self, vec3_t rel_pos)
{
	vectoangles(rel_pos, self->fb.desired_angle);
	if (self->fb.desired_angle[0] > 180)
	{
		self->fb.desired_angle[0] = 360 - self->fb.desired_angle[0];
	}
	else
	{
		self->fb.desired_angle[0] = 0 - self->fb.desired_angle[0];
	}

	// FIXME
	if (self->fb.state & HURT_SELF)
	{
		self->fb.desired_angle[0] = 180;
	}

	if (FrogbotOptionEnabled(FB_OPTION_DEBUG_MOVEMENT))
	{
		stuffcmd_flags(self, STUFFCMD_DEMOONLY, "//botcmd-desired %f %f %f %f\n", g_globalvars.time,
						PASSVEC3(self->fb.desired_angle));
	}

	// a marker the enemy was heard at is where they will show up, so keep aiming there, and a
	// spawn point being attacked is only fired at once the bot faces it
	if ((self->fb.look_object->ct != ctPlayer) && !self->fb.firing && !self->fb.rocketJumping
			&& !self->fb.predict_shoot && !self->s.v.waterlevel
			&& !(self->s.v.enemy
					&& (self->fb.look_object == g_edicts[self->s.v.enemy].fb.touch_marker))
			&& !BotAttackingRespawn(self))
	{
		BotLookAlongTravel(self, rel_pos);
	}
	else if ((self->fb.look_object->ct != ctPlayer) && self->fb.predict_shoot && !self->fb.firing
			&& !self->fb.rocketJumping)
	{
		BotPitchFromEye(self, rel_pos);
	}

	if (self->fb.look_object->ct == ctPlayer)
	{
		BotsModifyAimAtPlayerLogic(self);

		if (FrogbotOptionEnabled(FB_OPTION_DEBUG_MOVEMENT))
		{
			stuffcmd_flags(self, STUFFCMD_DEMOONLY, "//botcmd-modified %f %f %f %f\n",
							g_globalvars.time, PASSVEC3(self->fb.desired_angle));
		}

		BotTurnToTarget(self, self->fb.skill.aim_turn_delay, self->fb.skill.aim_turn_max);
	}
	else if (self->fb.predict_shoot && !self->fb.rocketJumping)
	{
		// the bot chose to look there, so there is nothing to react to
		BotTurnToTarget(self, 0, self->fb.skill.aim_turn_max * AIM_TURN_PREDICT_SCALE);
	}
	else
	{
		VectorClear(self->fb.aim_turn_rate);
	}
}

static void BotStopFiring(gedict_t *bot)
{
	qbool continuous = bot->fb.desired_weapon_impulse == 4 || bot->fb.desired_weapon_impulse == 5
			|| bot->fb.desired_weapon_impulse == 8;
	qbool correct_weapon = BotUsingCorrectWeapon(bot);
	qbool enemy_alive = bot->s.v.enemy && ISLIVE(&g_edicts[bot->s.v.enemy]);

	bot->fb.firing &= (continuous && correct_weapon && enemy_alive) || bot->fb.rocketJumping;
}

// Magic numbers here: 400 = 0.5 * sv_gravity
static qbool PredictSpot(gedict_t *self, gedict_t *enemy_, vec3_t testplace, float rel_time,
							float fallheight)
{
	VectorCopy(testplace, dropper->s.v.origin);
	dropper->s.v.flags = FL_ONGROUND_PARTIALGROUND;

	if (walkmove(dropper, 0, 0))
	{
		if (!droptofloor(dropper))
		{
			testplace[2] = testplace[2] - 400 * (rel_time * rel_time) - 38;

			return false;
		}

		if (dropper->s.v.origin[2] < fallheight)
		{
			testplace[2] = testplace[2] - 400 * (rel_time * rel_time) - 38;

			return false;
		}

		return true;
	}

	VectorCopy(enemy_->s.v.origin, testplace);

	return false;
}

static float EstimateTimeBasedOnSkill(gedict_t *self, float original_time)
{
	float dist = self->fb.skill.movement_estimate_error;

	return dist_random(original_time * (1 - dist), original_time * (1 + dist), 2);
}

static qbool PredictEnemyLocationInFuture(gedict_t *enemy, float rel_time)
{
	vec3_t testplace;
	float fallheight = enemy->s.v.origin[2] - 56
			+ enemy->s.v.velocity[2] * EstimateTimeBasedOnSkill(self, rel_time);
	float old_solid = enemy->s.v.solid;
	qbool predicted = false;

	enemy->s.v.solid = SOLID_NOT;
	VectorMA(enemy->s.v.origin, rel_time, enemy->s.v.velocity, testplace);
	testplace[2] += 36;

	if (PredictSpot(self, enemy, testplace, rel_time, fallheight))
	{
		VectorCopy(dropper->s.v.origin, self->fb.predict_origin);
		predicted = true;
	}
	else
	{
		vec3_t dir_forward;

		VectorSubtract(self->fb.predict_origin, enemy->s.v.origin, dir_forward);
		dir_forward[2] = 0;
		if ((vlen(dir_forward) > half_sv_maxspeed)
				|| (DotProduct(dir_forward, enemy->s.v.velocity) <= 0))
		{
			VectorCopy(testplace, self->fb.predict_origin);
			predicted = true;
		}
	}

	enemy->s.v.solid = old_solid;

	return predicted;
}

// This is when firing at buttons/doors etc
static void BotsFireAtWorldLogic(gedict_t *self, vec3_t rel_pos, float *rel_dist)
{
	VectorAdd(self->fb.look_object->s.v.absmin, self->fb.look_object->s.v.view_ofs, rel_pos);
	VectorSubtract(rel_pos, self->s.v.origin, rel_pos);
	*rel_dist = vlen(rel_pos);

	if (DM6FireAtDoor(self, rel_pos))
	{
		return;
	}

	if (*rel_dist < 160)
	{
		vec3_t rel_pos2;

		VectorSet(rel_pos2, rel_pos[0], rel_pos[1], 0);
		VectorNormalize(rel_pos2);
		VectorScale(rel_pos2, 160, rel_pos2);
		rel_pos[0] = rel_pos2[0];
		rel_pos[1] = rel_pos2[1];
		*rel_dist = 160;
	}
}
/*
 static qbool IsHitscanWeapon (int impulse)
 {
 return impulse == 1 || impulse == 2 || impulse == 3 || impulse == 8;
 }
 */
static qbool IsVelocityWeapon(int impulse)
{
	return (impulse == 4 || impulse == 5 || impulse == 6 || impulse == 7);
}

static qbool IsNailgun(int impulse)
{
	return (impulse == 4 || impulse == 5);
}

// When firing at another player
static void BotsAimAtPlayerLogic(gedict_t *self, vec3_t rel_pos, float *rel_dist)
{
	float rel_time = 0;

	VectorSubtract(self->fb.look_object->s.v.origin, self->s.v.origin, rel_pos);
	*rel_dist = vlen(rel_pos);

	if (IsVelocityWeapon(self->fb.desired_weapon_impulse) && !AttackFinished(self))
	{
		rel_time = *rel_dist / 1000;
		if (IsNailgun(self->fb.desired_weapon_impulse) && (self->ctf_flag & CTF_RUNE_HST))
		{
			rel_time /= (cvar("k_ctf_rune_power_hst") / 2) + 1;
		}
		else if (self->fb.desired_weapon_impulse == 6)
		{
			rel_time = *rel_dist / 600;
		}
		else if (cvar("k_midair") && (self->super_damage_finished > g_globalvars.time))
		{
			rel_time *= 0.5;
		}

		if (self->s.v.enemy && (self->fb.look_object == &g_edicts[self->s.v.enemy]))
		{
			if (PredictEnemyLocationInFuture(&g_edicts[self->s.v.enemy], rel_time))
			{
				if (FrogbotOptionEnabled(FB_OPTION_DEBUG_MOVEMENT))
				{
					stuffcmd(self, "//botpredict\n");
				}

				VectorSubtract(self->fb.predict_origin, self->s.v.origin, rel_pos);
			}
			else if (FrogbotOptionEnabled(FB_OPTION_DEBUG_MOVEMENT))
			{
				stuffcmd(self, "//bot-nonpredict-1\n");
			}
		}
		else if (FrogbotOptionEnabled(FB_OPTION_DEBUG_MOVEMENT))
		{
			stuffcmd(self, "//bot-nonpredict-2 (%s)\n",
						self->fb.look_object ? self->fb.look_object->classname : "//");
		}
	}
	else if (FrogbotOptionEnabled(FB_OPTION_DEBUG_MOVEMENT))
	{
		stuffcmd(self, "//bot-nonpredict-3 (desired %d)\n", self->fb.desired_weapon_impulse);
	}
}

static qbool HorizontalVelocityCheck(vec3_t velocity, float threshold)
{
	float value = velocity[0] * velocity[0] + velocity[1] * velocity[1];

	return (value > (threshold * threshold));
}

static qbool BotPreAimed(gedict_t *self)
{
	return (fabs(anglefix(anglemod(self->fb.desired_angle[YAW]) - anglemod(self->s.v.v_angle[YAW])))
			< PREAIM_ANGLE)
			&& (fabs(anglefix(anglemod(self->fb.desired_angle[PITCH])
					- anglemod(self->s.v.v_angle[PITCH]))) < PREAIM_ANGLE);
}

static void CalculateVolatility(gedict_t *self)
{
	float volatility = self->fb.skill.current_volatility;
	gedict_t *opponent = self->fb.look_object;
	int vol_flags = 0;

	if (opponent != self->fb.prev_look_object)
	{
		// Treat as if they hadn't seen player before
		volatility = self->fb.skill.initial_volatility;
		self->fb.min_fire_time = g_globalvars.time + self->fb.skill.awareness_delay
				* (BotPreAimed(self) ? PREAIM_REACTION : 1);
		self->fb.last_rndaim_time = 0;

		vol_flags = 1;
	}
	else
	{
		vec3_t bot_direction;
		vec3_t enemy_direction;
		float same_direction = 0.0f;

		VectorCopy(self->s.v.velocity, bot_direction);
		VectorCopy(opponent->s.v.velocity, enemy_direction);
		volatility *= self->fb.skill.reduce_volatility;

		// Ownspeed penalty
		if (HorizontalVelocityCheck(self->s.v.velocity,
									self->fb.skill.ownspeed_volatility_threshold))
		{
			volatility += self->fb.skill.ownspeed_volatility;
			vol_flags = 2;
		}

		// Speed penalty
		if (HorizontalVelocityCheck(opponent->s.v.velocity,
									self->fb.skill.enemyspeed_volatility_threshold))
		{
			volatility += self->fb.skill.enemyspeed_volatility;
			vol_flags |= 4;
		}

		VectorNormalize(bot_direction);
		VectorNormalize(enemy_direction);
		same_direction = DotProduct(bot_direction, enemy_direction);

		// Direction penalty ... if we're going in same direction, no penalty
		volatility += (1 - same_direction) * (self->fb.skill.enemydirection_volatility / 2);
		vol_flags |= 8;

		// Pain penalty - if they are being attacked, not as accurate
		if (!lgc_enabled() && self->fb.last_hurt && ((g_globalvars.time - self->fb.last_hurt) < 1.0f))
		{
			volatility += self->fb.skill.pain_volatility;
		}

		// Midair penalty - if we're in midair, not as accurate
		if (!((int)self->s.v.flags & FL_ONGROUND_PARTIALGROUND))
		{
			volatility += self->fb.skill.self_midair_volatility;
		}

		if (!((int)opponent->s.v.flags & FL_ONGROUND_PARTIALGROUND))
		{
			volatility += self->fb.skill.opponent_midair_volatility;
		}

		volatility = bound(self->fb.skill.min_volatility,
							volatility * self->fb.skill.reduce_volatility,
							self->fb.skill.max_volatility);
	}

	self->fb.skill.current_volatility = volatility;
}

static float anglefix(float angle)
{
	if (angle >= 180)
	{
		angle -= 360;
	}
	else if (angle <= -180)
	{
		angle += 360;
	}

	return angle;
}

// turn the view smoothly from where it is towards angle
static float BotEaseView(gedict_t *self, int axis, float angle)
{
	float diff = anglefix(anglemod(angle) - anglemod(self->s.v.v_angle[axis]));

	return self->s.v.v_angle[axis] + diff * min(1, LOOK_EASE * g_globalvars.frametime);
}

// pitch the view towards rel_pos as seen from the eye
static void BotPitchFromEye(gedict_t *self, vec3_t rel_pos)
{
	vec3_t from_eye, angles;

	// HurtSelfLogic fires the rocket at the bot's feet only once it looks down
	if (self->fb.state & HURT_SELF)
	{
		return;
	}

	// markers sit at origin height, so from the origin the view would be dead level
	VectorCopy(rel_pos, from_eye);
	from_eye[2] -= self->s.v.view_ofs[2];
	vectoangles(from_eye, angles);
	self->fb.desired_angle[PITCH] = BotEaseView(self, PITCH, -angles[PITCH]);
}

// where the route leads a little ahead of the bot
static qbool BotRouteLookSpot(gedict_t *self, vec3_t spot)
{
	gedict_t *goal = &g_edicts[self->s.v.goalentity];
	gedict_t *goal_marker = (goal == world || (self->fb.state & RUNAWAY)) ? NULL : goal->fb.touch_marker;
	gedict_t *m = self->fb.linked_marker;
	vec3_t to;
	int i;

	if (!m)
	{
		return false;
	}

	for (i = 0; i < 3; ++i)
	{
		gedict_t *next;

		VectorAdd(m->s.v.absmin, m->s.v.view_ofs, spot);
		VectorSubtract(spot, self->s.v.origin, to);
		to[2] = 0;
		if ((VectorLength(to) >= LOOK_AHEAD) || !goal_marker || (m == goal_marker))
		{
			break;
		}

		next = RouteNextMarker(m, goal_marker, self->fb.canRocketJump);
		if (!next)
		{
			break;
		}

		m = next;
	}

	VectorSubtract(spot, self->s.v.origin, to);
	to[2] = 0;

	return (VectorLength(to) > 32);
}

// people look along the way they are going, past the next turn, and turn their view there smoothly
static void BotLookAlongTravel(gedict_t *self, vec3_t rel_pos)
{
	float yaw = self->fb.desired_angle[YAW];

	BotPitchFromEye(self, rel_pos);

	if (sqrt(self->s.v.velocity[0] * self->s.v.velocity[0]
			+ self->s.v.velocity[1] * self->s.v.velocity[1]) >= LOOK_TRAVEL_SPEED)
	{
		vec3_t dir, spot;

		if (BotRouteLookSpot(self, spot))
		{
			VectorSubtract(spot, self->s.v.origin, dir);
			dir[2] = 0;
		}
		else
		{
			VectorSet(dir, self->s.v.velocity[0], self->s.v.velocity[1], 0);
		}

		yaw = vectoyaw(dir);
	}

	// follow the heading loosely, so a swerve, a bounce or slowing to a walk doesn't swing the view
	if (g_globalvars.time - self->fb.travel_time > 0.5)
	{
		self->fb.travel_yaw = self->s.v.v_angle[YAW];
	}
	self->fb.travel_time = g_globalvars.time;
	self->fb.travel_yaw += anglefix(anglemod(yaw) - anglemod(self->fb.travel_yaw))
			* min(1, LOOK_HEADING_EASE * g_globalvars.frametime);
	yaw = self->fb.travel_yaw;

	self->fb.desired_angle[YAW] = BotEaseView(self, YAW, yaw);
}

// people react after a moment and flick onto a player, often past them, but keep up once tracking
static void BotTurnToTarget(gedict_t *self, float max_delay, float max_speed)
{
	float dt = max(0.001, g_globalvars.frametime);
	float freq = self->fb.skill.aim_turn_speed;
	qbool fresh = (self->fb.look_object != self->fb.prev_look_object);
	int i;

	if (fresh)
	{
		self->fb.aim_turn_time = g_globalvars.time + g_random() * max_delay;
		VectorCopy(self->fb.desired_angle, self->fb.aim_target);
	}

	for (i = PITCH; i <= YAW; ++i)
	{
		float target = self->fb.desired_angle[i];
		float track = bound(-AIM_TURN_TRACK_MAX,
				anglefix(anglemod(target) - anglemod(self->fb.aim_target[i])) / dt,
				AIM_TURN_TRACK_MAX);
		float error = anglefix(anglemod(target) - anglemod(self->s.v.v_angle[i]));
		float *speed = &self->fb.aim_turn_rate[i];

		self->fb.aim_target[i] = target;

		if (g_globalvars.time < self->fb.aim_turn_time)
		{
			*speed = 0;
		}
		else
		{
			// people track a player far more tightly than they flick onto one
			float f = (fabs(error) < AIM_TURN_NEAR) ? AIM_TURN_NEAR_SPEED : freq;

			*speed += (f * f * error + 2 * AIM_TURN_DAMPING * f * (track - *speed)) * dt;
			// no faster than a hard flick of the mouse
			*speed = bound(-max_speed, *speed, max_speed);
		}

		self->fb.desired_angle[i] = self->s.v.v_angle[i] + *speed * dt;
	}
}

// Called after desired angles have been set to aim at the player
static void BotsModifyAimAtPlayerLogic(gedict_t *self)
{
	fb_botaim_t *pitch = &self->fb.skill.aim_params[PITCH];
	fb_botaim_t *yaw = &self->fb.skill.aim_params[YAW];

	float raw_pitch_diff = anglefix(
			anglemod(self->fb.desired_angle[PITCH]) - anglemod(self->s.v.angles[PITCH]));
	float raw_yaw_diff = anglefix(
			anglemod(self->fb.desired_angle[YAW]) - anglemod(self->s.v.angles[YAW]));

	float pitch_rnd, yaw_rnd;

	float threshold_time;

	// Run every frame so it decreases correctly (also resets last_rndaim_time)
	CalculateVolatility(self);

	threshold_time = self->fb.last_rndaim_time + 0.3;
	if (self->fb.firing)
	{
		qbool is_antilag_1 = IsAntilag1();
		float next_shot = self->attack_finished;

		if ((int)self->s.v.weapon & (IT_LIGHTNING | IT_EITHER_NAILGUN))
			next_shot = is_antilag_1 ? self->client_nextthink : self->s.v.nextthink;
		if (is_antilag_1)
			next_shot = g_globalvars.time + (next_shot - self->client_time);

		threshold_time = next_shot - g_globalvars.frametime;
	}

	if (g_globalvars.time > threshold_time)
	{
		float pitch_diff, yaw_diff;
		//float lg_percent = (float)self->ps.wpn[wpLG].hits / max(1, self->ps.wpn[wpLG].attacks);

		pitch_diff = bound(pitch->minimum, fabs(raw_pitch_diff) * pitch->scale, pitch->maximum);
		yaw_diff = bound(yaw->minimum, fabs(raw_yaw_diff) * yaw->scale, yaw->maximum);

		pitch_rnd = dist_random(-pitch_diff, pitch_diff,
								pitch->multiplier * self->fb.skill.current_volatility);
		yaw_rnd = dist_random(-yaw_diff, yaw_diff,
								yaw->multiplier * self->fb.skill.current_volatility);

		if (g_random() < 0.8)
		{
			// Randomise the amount but not the side that we're aiming on
			yaw_rnd = (self->fb.last_rndaim[YAW] > 0 ? 1 : -1) * fabs(yaw_rnd);
			pitch_rnd = (self->fb.last_rndaim[PITCH] > 0 ? 1 : -1) * fabs(pitch_rnd);
		}

		self->fb.last_rndaim_time = g_globalvars.time;
		self->fb.last_rndaim[YAW] = yaw_rnd;
		self->fb.last_rndaim[PITCH] = pitch_rnd;
	}
	else
	{
		yaw_rnd = self->fb.last_rndaim[YAW];
		pitch_rnd = self->fb.last_rndaim[PITCH];
	}

	self->fb.desired_angle[PITCH] = bound(-70, self->fb.desired_angle[PITCH] + pitch_rnd, 80);
	self->fb.desired_angle[YAW] += yaw_rnd;
}

// Aim lower over longer distances?
// FIXME: we already allow for gravity in predicting where to fire - should this test for the enemy being on the ground?
static void BotsAimAtFloor(gedict_t *self, vec3_t rel_pos, float rel_dist)
{
	qbool is_midair = cvar("k_midair");

	if ((self->fb.desired_weapon_impulse == 7) && (rel_dist > 96) && !is_midair)
	{
		// If clear space below player...
		traceline(self->s.v.origin[0], self->s.v.origin[1], self->s.v.origin[2] + 16,
					self->s.v.origin[0] + rel_pos[0], self->s.v.origin[1] + rel_pos[1],
					self->s.v.origin[2] + rel_pos[2] - 22, true, self);
		if (g_globalvars.trace_fraction == 1)
		{
			rel_pos[2] -= 38;
		}
	}
	else if (is_midair)
	{
		// Always aim for the feet when player is on ground
		// FIXME: BotsAimAtPlayerLogic already sets rel_pos to origin, then SetFireButton raises it again, but we artificially lower it here... argh!
		if ((int)self->fb.look_object->s.v.flags & FL_ONGROUND)
		{
			rel_pos[2] -= 20;
		}
	}
}

static void FireAtSpawnPoint(gedict_t *self)
{
	gedict_t *resp;
	for (resp = world; (resp = trap_findradius(resp, self->s.v.origin, 1000));)
	{
		if (streq(resp->classname, "info_player_deathmatch"))
		{
			vec3_t test;
			VectorCopy(self->s.v.origin, test);
			test[2] += 16;
			if (VectorDistance(resp->s.v.origin, test) > 160)
			{
				if (VisibleEntity(resp))
				{
					float ang1, ang2;
					vec3_t diff;

					self->fb.desired_weapon_impulse = 7;
					self->fb.look_object = resp;
					VectorCopy(resp->s.v.origin, self->fb.predict_origin);
					self->fb.predict_origin[2] += 16;
					self->fb.old_linked_marker = NULL;

					VectorSubtract(resp->s.v.origin, self->s.v.origin, diff);
					ang2 = vectoyaw(diff);
					ang1 = anglemod(self->s.v.angles[1] - ang2);
					self->fb.firing |= (ang1 < 20 || ang1 > 340);

					return;
				}
			}
		}
	}
}

// When duelling, try and spawn frag.
static void AttackRespawns(gedict_t *self)
{
	gedict_t *enemy_ = &g_edicts[self->s.v.enemy];
	qbool has_rl = ((int)self->s.v.items & IT_ROCKET_LAUNCHER) && self->s.v.ammo_rockets > 3;

	if (isRA() || isHoonyModeDuel() || !isDuel())
	{
		return;
	}

	if (ISDEAD(enemy_))
	{
		if (enemy_->fb.last_death + ATTACK_RESPAWN_TIME >= g_globalvars.time)
		{
			if (self->fb.skill.attack_respawns)
			{
				if (has_rl && !self->fb.rocketJumping)
				{
					if (g_random() > 0.15)
					{
						FireAtSpawnPoint(self);
					}
				}
			}
		}
	}
}

void BotsFireLogic(void)
{
	vec3_t rel_pos;

	BotStopFiring(self);

	AttackRespawns(self);

	// a_attackfix()
	if (!self->fb.rocketJumping && (self->s.v.enemy == 0) && !(self->fb.state & SHOT_FOR_LUCK))
	{
		self->fb.firing = false;
	}

	if (self->fb.look_object)
	{
		float rel_dist = 0;

		if (self->fb.look_object->ct == ctPlayer)
		{
			BotsAimAtPlayerLogic(self, rel_pos, &rel_dist);
		}
		else
		{
			BotsFireAtWorldLogic(self, rel_pos, &rel_dist);
		}

		BotsAimAtFloor(self, rel_pos, rel_dist);

		if (!self->fb.rocketJumping)
		{
			SetFireButton(self, rel_pos, rel_dist);
		}

		BotSetDesiredAngles(self, rel_pos);
	}
}

#endif // BOT_SUPPORT
