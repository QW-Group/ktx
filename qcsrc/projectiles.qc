/*
 * Projectiles, both the server's and our own predictions of them.
 *
 * A shot we predict appears immediately as a local projectile. A round trip
 * later the server's own copy arrives; if the two look like the same shot we
 * hand over, easing across the positional disagreement so the player does not
 * see the rocket jump, and keeping the trail unbroken.
 *
 * Motion is integrated here per rendered frame rather than left to the engine's
 * entity physics, which runs on a coarse fixed tick: a rocket leaving the
 * muzzle a few units from the camera would visibly stutter.
 *
 * The engine owns every entity the server sent, and routes later updates to it
 * by entity number, so those are never removed here. Local projectiles are
 * ours alone and can be removed freely.
 */

enum
{
	PROJ_LINEAR,	// rockets, nails: straight line
	PROJ_GRENADE	// bounces under gravity
};

.float	proj_kind;

float Mover_Time(void);	// from mover.qc

/*
 * The sample a straight-line projectile is extrapolated from: the last position
 * the server reported, or for one of ours, the muzzle it left. Grenades bounce,
 * so they are simulated from here rather than extrapolated.
 */
.vector	s_origin;
.vector	s_velocity;
/*
 * The server time that position is for, as stamped by the server.
 *
 * This relies on the accurate-timings protocol extension, which makes `time`
 * run on the server's clock. That moves with when each packet turns up, and a
 * rocket goes a unit in every millisecond of it, so projectiles go by the even
 * clock the movers go by, Mover_Time. A fresh update can be stamped slightly
 * ahead of it, and the interval since the sample is negative for a moment.
 */
.float	s_time;
.float	s_time_before;	// ... and the sample's before it, which says how long a server frame is

.float	owner_num;		// entity number of the player who fired
.vector	s_spawn_origin;	// where the server says it was fired from, if it says
/*
 * For our own, as the server sends them: our weapon clock when it was fired,
 * and the server time it explodes at, which is 0 for one that explodes where it
 * hits. Both are 0 when the server has not sent them.
 */
.float	fire_clock;
.float	explode_time;
.float	sv_effects;		// the server's effect bits (SVEF_*), not the engine's
.float	is_local;		// our own prediction, not an entity the server sent
.float	introduced;		// the server's, once its appearance has been dealt with
.float	gone_off;		// the server's, whose explosion has been shown already; see knock.qc
.float	is_hook;		// a grappling hook, which trails a chain to its owner
.float	hook_custom;	// ... made of the star and chain models

.float	endtime;		// server time a local projectile gives up at

.vector	sim_origin;		// grenade simulation, carried between frames
.vector	sim_angles;
.float	sim_time;
.float	angle_time;
.float	at_rest;

.float	trail_fx;
.vector	trail_org;		// last point we emitted trail from
.float	trail_time;
.float	trail_started;	// our own projectile has left TRAIL_OWN_START behind

.float	debug_count;

// Easing applied after taking over from a local prediction.
.float	handoff_from;
.float	handoff_until;
.vector	handoff_delta;
.float	handoff_guard;		// only our rockets ahead of the server
.float	handoff_linear;		// use one linear window on approach to a static wall
.float	handoff_contact_until;	// fade the last safe point, then hide until removal
.float	handoff_hold_until;	// short visual hold while the contact is unconfirmed

// ==========================================================================
// Trails
// ==========================================================================

/*
 * The trail effect for a rocket or a grenade, by what the user chose with
 * r_rockettrail or r_grenadetrail.
 *
 * ezQuake applies those cvars itself, to the TR_ROCKET and TR_GRENADE effects,
 * every time a trail is drawn. Choosing here as well would apply them twice,
 * so there the natural effect is asked for whatever they say.
 *
 * FTE applies them only to its own entities, so here is its choice, repeated:
 * 0 is no trail, 1 the model's natural one, 2 the other projectile's, 3 to 9
 * the trails named below, and anything else the name of a particle effect, or
 * the natural trail if there is none by that name.
 */
static float Projectile_TrailEffect(float is_grenade)
{
	string want;
	float number, named;

	if (engine_is_ezquake)
		return particleeffectnum(is_grenade ? "TR_GRENADE" : "TR_ROCKET");

	want = cvar_string(is_grenade ? "r_grenadetrail" : "r_rockettrail");
	// towards zero, as the engine's conversion to an integer goes
	number = stof(want);
	number = (number < 0) ? ceil(number) : floor(number);

	if (!number)
	{
		if (substring(want, 0, 1) == "0")
			return 0;

		named = particleeffectnum(want);
		if (named)
			return named;
	}

	if (number == 2)
		is_grenade = !is_grenade;
	else if (number == 3)
		return particleeffectnum("TR_ALTROCKET");
	else if (number == 4)
		return particleeffectnum("TR_BLOOD");
	else if (number == 5)
		return particleeffectnum("TR_SLIGHTBLOOD");
	else if (number == 6)
		return particleeffectnum("TR_WIZSPIKE");
	else if (number == 7)
		return particleeffectnum("TR_KNIGHTSPIKE");
	else if (number == 8)
		return particleeffectnum("TR_VORESPIKE");
	else if (number == 9)
		return particleeffectnum("TE_RAILTRAIL");

	return particleeffectnum(is_grenade ? "TR_GRENADE" : "TR_ROCKET");
}

/*
 * What kind of projectile a model is, and the trail and tumble that come with
 * that. The model's own flags say which, so this is the same answer for one we
 * predicted and one the server sent.
 */
static void Projectile_Classify(entity e)
{
	if (e.modelflags & MF_GRENADE)
	{
		e.proj_kind = PROJ_GRENADE;
		e.avelocity = GRENADE_SPIN;
		e.trail_fx = Projectile_TrailEffect(TRUE);
		return;
	}

	e.proj_kind = PROJ_LINEAR;

	if (e.modelflags & MF_ROCKET)
		e.trail_fx = Projectile_TrailEffect(FALSE);

	// the stock hook is the vore's missile, and trails as one
	if (e.is_hook && (e.modelflags & MF_TRACER3))
		e.trail_fx = particleeffectnum("TR_VORESPIKE");
}

// Every projectile has its trail origin seeded when it is created, so this only
// ever continues one.
static void Projectile_EmitTrail(void)
{
	vector step, to;
	float pieces;

	if (!self.trail_fx)
		return;

	// Space emissions out so a high frame rate does not pile particles up.
	if (cltime < self.trail_time)
		return;

	/*
	 * Laid in pieces, each starting where the one before it ended. ezQuake can
	 * take a piece longer than 140 units for an entity that jumped, and draw
	 * none of it. The first piece of a projectile is a long one: from the muzzle
	 * to where the server's catch-up for its shooter's latency has put it.
	 */
	pieces = ceil(vlen(self.origin - self.trail_org) / TRAIL_PIECE_MAX);
	step = (self.origin - self.trail_org) * (1 / max(1, pieces));

	for (; pieces > 1; pieces--)
	{
		to = self.trail_org + step;
		trailparticles(self.trail_fx, self, self.trail_org, to);
		self.trail_org = to;
	}

	trailparticles(self.trail_fx, self, self.trail_org, self.origin);
	self.trail_org = self.origin;
	self.trail_time = cltime + TRAIL_PERIOD;
}

// ==========================================================================
// Motion
// ==========================================================================

/*
 * Keep the entities the server sends out of a projectile's traces.
 *
 * QuakeWorld marks every packet entity solid on the client, so an unrestricted
 * trace also stops on players and items, and only the server decides what a
 * projectile hits. Clearing the low bit of dimension_hit drops network
 * entities from the trace. The plats, doors and trains the server hands to us
 * are entities of ours, and stop it as they do on the server; see mover.qc.
 */
static void Projectile_TraceSkipNetwork(entity e)
{
	e.dimension_hit = TRACE_SKIP_NETWORK;
}

static vector Projectile_ClipVelocity(vector vel, vector normal, float overbounce)
{
	float backoff = (vel * normal) * overbounce;
	vector out = vel - normal * backoff;

	// Spelled out per component: fteqcc cannot index a vector at run time in
	// version 6 bytecode, and compiles out[i] into code that fails.
	if (out_x > -0.1 && out_x < 0.1)
		out_x = 0;
	if (out_y > -0.1 && out_y < 0.1)
		out_y = 0;
	if (out_z > -0.1 && out_z < 0.1)
		out_z = 0;

	return out;
}

/*
 * Grenade flight. Gravity is applied in two halves either side of the move,
 * which is what the server's physics does, so the arcs agree.
 */
static void Projectile_Bounce(entity e, float dt, float spin)
{
	float movetime = dt, bumps;
	float bouncestop = (60 / 800) * sv_gravity;
	vector to, org = e.sim_origin;
	float d;

	if (e.at_rest)
	{
		// A grenade at rest stays put until the server says it moved again.
		if (e.velocity_z >= 1 / 32)
			e.at_rest = FALSE;
		else
			return;
	}

	e.velocity_z -= 0.5 * dt * sv_gravity;

	if (spin)
	{
		e.sim_angles += e.avelocity * dt;
		e.angles = e.sim_angles;
	}

	for (bumps = 0; bumps < BOUNCE_MAX_BUMPS && movetime > 0; bumps++)
	{
		to = org + e.velocity * movetime;
		traceline(org, to, MOVE_NOMONSTERS, e);
		org = trace_endpos;

		if (trace_fraction == 1)
			break;

		movetime *= 1 - min(1, trace_fraction);
		e.velocity = Projectile_ClipVelocity(e.velocity, trace_plane_normal,
		                                     1 + BOUNCE_FACTOR);

		d = trace_plane_normal * e.velocity;

		// Settle once it is only trickling along a floor.
		if (trace_plane_normal_z > 0.7 && d < bouncestop && d > -bouncestop)
		{
			e.at_rest = TRUE;
			e.velocity = '0 0 0';
			e.avelocity = '0 0 0';
			break;
		}

		e.at_rest = FALSE;
	}

	if (!e.at_rest)
		e.velocity_z -= 0.5 * dt * sv_gravity;

	e.sim_origin = org;
}

/*
 * Take a grenade back along its arc, for a sample stamped ahead of the present.
 * dt is negative. The step is at most a server frame, so it is one straight
 * move with no bounce; the trace only keeps it out of the world.
 */
static void Projectile_Rewind(entity e, float dt)
{
	if (e.at_rest)
		return;

	e.velocity_z -= 0.5 * dt * sv_gravity;

	traceline(e.sim_origin, e.sim_origin + e.velocity * dt, MOVE_NOMONSTERS, e);
	e.sim_origin = trace_endpos;

	e.velocity_z -= 0.5 * dt * sv_gravity;
}

// Bring the grenade simulation to the present.
static void Projectile_Advance(float spin)
{
	float now = Mover_Time();
	float dt = now - self.sim_time;

	self.sim_time = now;

	if (dt > 0)
		Projectile_Bounce(self, dt, spin);
	else if (dt < 0)
		Projectile_Rewind(self, dt);
}

/*
 * Start sim's grenade simulation from the latest sample the server sent of
 * grenade e, which is the same entity unless the grenade is being run on apart
 * from the one drawn.
 */
static void Projectile_SeatGrenade(entity sim, entity e)
{
	sim.sim_origin = e.s_origin;
	sim.velocity = e.s_velocity;
	sim.sim_time = e.s_time;
	sim.at_rest = vlen(e.s_velocity) < 1;
	sim.avelocity = sim.at_rest ? '0 0 0' : GRENADE_SPIN;
}

static entity	fuse_runner;	// a grenade is run on to its fuse in this, not in the one drawn

/*
 * Where one of the server's grenades goes off as its fuse runs out at
 * explode_time, run on from its latest sample.
 *
 * The server runs a grenade's think before it moves the grenade in a frame,
 * and runs it in the first frame whose time is no more than that frame's
 * length short of the think's. So the grenade goes off where the frame before
 * that one left it, and it is run on here a whole frame at a time to there;
 * most often that is where the latest sample has it. A sample is stamped with
 * the time of the frame that moved the grenade there. The frames are taken to
 * be as long as the last two samples are apart, and SERVER_FRAME long where
 * that is not a frame's length. A frame out puts the grenade out by as far as
 * it goes in one, which is nothing once it is at rest.
 */
vector Projectile_FuseOrigin(entity e)
{
	float frame = e.s_time - e.s_time_before;
	float moves;

	if (frame <= 0 || frame > SERVER_FRAME_MAX)
		frame = SERVER_FRAME;

	// the frames after the sample that come before the one the think runs in
	moves = ceil((e.explode_time - e.s_time) / frame) - 2;

	if (moves <= 0)
		return e.s_origin;

	if (fuse_runner == world)
	{
		fuse_runner = spawn();
		Projectile_TraceSkipNetwork(fuse_runner);
	}

	Projectile_SeatGrenade(fuse_runner, e);

	for (float i = 0; i < moves; i++)
		Projectile_Bounce(fuse_runner, frame, FALSE);

	return fuse_runner.sim_origin;
}

/*
 * The glow the server asked for with its effect bits. The engine lights an
 * ordinary entity that carries them, but leaves one drawn from here alone, so
 * this follows what it does there: the largest radius of the bits that are
 * set, the tints added up, and the plain colour only when there is no tint.
 */
static void Projectile_EffectLight(void)
{
	float fx = self.sv_effects;
	float tinted = fx & (SVEF_RED | SVEF_GREEN | SVEF_BLUE);
	float radius = 0;
	vector colour = '0 0 0';

	if (fx & SVEF_BRIGHTLIGHT)
	{
		radius = max(radius, EFFECT_BRIGHT_RADIUS);
		if (!tinted)
			colour += EFFECT_LIGHT_PLAIN;
	}

	if (fx & SVEF_DIMLIGHT)
	{
		radius = max(radius, EFFECT_LIGHT_RADIUS);
		if (!tinted)
			colour += EFFECT_LIGHT_PLAIN;
	}

	if (fx & SVEF_BLUE)
	{
		radius = max(radius, EFFECT_LIGHT_RADIUS);
		colour += EFFECT_LIGHT_BLUE;
	}

	if (fx & SVEF_RED)
	{
		radius = max(radius, EFFECT_LIGHT_RADIUS);
		colour += EFFECT_LIGHT_RED;
	}

	if (fx & SVEF_GREEN)
	{
		radius = max(radius, EFFECT_LIGHT_RADIUS);
		colour += EFFECT_LIGHT_GREEN;
	}

	if (radius)
		dynamiclight_add(self.origin, radius, colour);
}

/*
 * The light a rocket carries, by the user's settings.
 *
 * ezQuake's light belongs to its rocket trail, whose colour it can follow, and
 * comes with every request for TR_ROCKET, so there a trail of no length asks
 * for it; our own rocket has a light before it has a trail. FTE lights only its
 * own entities, so here is its light, repeated: the colour and radius of
 * r_rocketlight_colour, the radius scaled by r_rocketlight.
 */
static void Projectile_RocketLight(void)
{
	float radius = ROCKET_LIGHT_RADIUS;
	vector colour = ROCKET_LIGHT_COLOUR;
	float scale;

	if (engine_is_ezquake)
	{
		trailparticles(self.trail_fx, self, self.origin, self.origin);
		return;
	}

	scale = cvar("r_rocketlight");

	if (!scale)
		return;

	if (tokenize(cvar_string("r_rocketlight_colour")) >= 4)
	{
		colour = [stof(argv(0)), stof(argv(1)), stof(argv(2))];
		radius = stof(argv(3));
	}

	dynamiclight_add(self.origin, radius * scale, colour);
}

// Where a straight-line projectile is now, carried on from its last sample.
static inline vector Projectile_LinearOrigin(entity e)
{
	float now = Mover_Time();
	return e.s_origin + e.s_velocity * (now - e.s_time);
}

// Ease out whatever disagreement was left when we took over a prediction.
static vector Projectile_Smoothed(vector authoritative)
{
	float frac;

	if (cltime >= self.handoff_until)
		return authoritative;

	frac = (cltime - self.handoff_from) / (self.handoff_until - self.handoff_from);
	frac = bound(0, frac, 1);
	if (!self.handoff_linear)
		frac = frac * frac * (3 - 2 * frac);

	return authoritative - self.handoff_delta * (1 - frac);
}

// from knock.qc
float Knock_Enabled(void);
void Knock_Explode(float fire, vector at);

const float HIT_PLAYER_NEAR	= 48;	// a rocket that passes this near a player may have hit them

/*
 * One of our own rockets has stopped at the world, or at a plat, door or train
 * of ours, at trace_endpos: it goes off there. The server's explosion comes a
 * round trip after the shot, and is then not shown again. One that has passed
 * near another player may have hit them, so its explosion is the server's.
 */
static void Projectile_HitWorld(entity e)
{
	vector at = trace_endpos, dir = normalize(e.s_velocity), o;
	float along, there;

	if (!(e.modelflags & MF_ROCKET) || !Knock_Enabled())
		return;

	// the server takes it away in the sky
	if (pointcontents(at) == CONTENT_SKY)
		return;

	for (float i = 1; i <= 32; i++)
	{
		there = getentity(i, GE_ACTIVE);
		if (i == player_localentnum || !there)
			continue;

		o = getentity(i, GE_ORIGIN) - e.s_origin;
		along = bound(0, o * dir, vlen(at - e.s_origin));
		if (vlen(o - dir * along) < HIT_PLAYER_NEAR)
			return;
	}

	Knock_Explode(e.fire_clock, at - dir * 8);
}

/*
 * Advance a prediction of our own. Returns false once it should stop existing:
 * it has served its purpose, or it has run into something.
 */
static float Projectile_MoveLocal(void)
{
	vector org;

	// A prediction only has to last until the server's copy could arrive.
	if (Mover_Time() >= self.endtime)
	{
		if (autocvar_cl_predict_debug)
			print("proj: local expired unclaimed\n");
		return FALSE;
	}

	if (self.proj_kind == PROJ_GRENADE)
	{
		Projectile_Advance(TRUE);
		setorigin(self, self.sim_origin);
		return TRUE;
	}

	org = Projectile_LinearOrigin(self);

	// Sweep from where it was drawn to a little beyond where it is going, so it
	// stops at the wall rather than a frame inside it.
	traceline(self.origin, org + self.s_velocity * IMPACT_LOOKAHEAD,
	          MOVE_NOMONSTERS, self);
	if (trace_fraction < 1)
	{
		if (autocvar_cl_predict_debug)
			print("proj: local hit world\n");
		Projectile_HitWorld(self);
		return FALSE;
	}

	setorigin(self, org);
	return TRUE;
}

vector Mover_GrenadeOrigin(entity grenade);

/*
 * Grenades are corrected every server frame, because their bouncing cannot be
 * reproduced from the initial snapshot alone. Simulate forward from the last
 * correction rather than dead reckoning.
 */
static void Projectile_MoveServerGrenade(void)
{
	float dt;

	Projectile_Advance(FALSE);

	// Spin runs on render time so it stays smooth between corrections.
	dt = max(0, cltime - self.angle_time);
	self.angle_time = cltime;
	if (dt > 0)
	{
		self.sim_angles += self.avelocity * min(dt, SPIN_STEP_MAX);
		self.angles = self.sim_angles;
	}

	vector org = self.sim_origin;
	if (self.at_rest && vlen(self.s_velocity) < 1)
		org = Mover_GrenadeOrigin(self);

	setorigin(self, Projectile_Smoothed(org));
}

// Cover a short wait for the server with the last safe model, not a predicted
// explosion. A delayed or missing event must not leave a permanent model.
const float HANDOFF_CONTACT_FADE = 0.2;
const float HANDOFF_CONTACT_HOLD = 0.02;
static float Projectile_MoveServerLinear(void)
{
	vector authoritative = Projectile_LinearOrigin(self);
	vector org = Projectile_Smoothed(authoritative);

	if (self.handoff_guard)
	{
		if (self.handoff_contact_until)
		{
			if (cltime >= self.handoff_contact_until)
				return FALSE;

			// A mover can cover even a stationary model during the fade.
			traceline(self.origin, self.origin, MOVE_NOMONSTERS, self);
			if (trace_startsolid || trace_allsolid || trace_fraction < 1)
				return FALSE;

			self.alpha = min(1, (self.handoff_contact_until - cltime) / HANDOFF_CONTACT_FADE);
			return TRUE;
		}

		// Keep the last point as the anchor until the path clears. The
		// extrapolated server point may already be beyond the obstruction.
		traceline(self.origin, org, MOVE_NOMONSTERS, self);
		// A start within DIST_EPSILON of a surface also gives a fraction of 0
		// without being in it. Against the world that is an ordinary contact; a
		// box entity reports the same from the inside, so those stay hidden.
		if (trace_startsolid || trace_allsolid
			|| (trace_fraction <= 0 && (trace_ent != world || trace_networkentity)))
		{
			self.trail_started = FALSE;
			return FALSE;
		}
		if (trace_fraction < 1)
		{
			vector contact = trace_endpos;
			vector normal = trace_plane_normal;
			// The trace endpoint can be backed off from the actual surface.
			vector past = contact + normalize(org - self.origin) * min(1, vlen(org - contact));
			float sky = (pointcontents(contact) == CONTENT_SKY || pointcontents(past) == CONTENT_SKY);
			self.trail_started = FALSE;
			if (sky)
				return FALSE;

			// Keep an expired hold hidden until a clear sweep resets it.
			if (self.handoff_hold_until && cltime >= self.handoff_hold_until)
				return FALSE;

			// Only a clean world hit on both paths can retire the visual.
			// A moving brush can clear the path again on the next frame.
			if (trace_ent == world && !trace_networkentity)
			{
				traceline(authoritative, org, MOVE_NOMONSTERS, self);
				if (trace_fraction < 1 && pointcontents(trace_endpos) == CONTENT_SKY)
					return FALSE;
				if (!trace_startsolid && !trace_allsolid && trace_fraction > 0
					&& trace_fraction < 1 && trace_ent == world && !trace_networkentity
					&& vlen(trace_endpos - contact) <= 1 && trace_plane_normal * normal >= 0.99)
				{
					// Keep the previous point. Never carry the model through the wall.
					self.handoff_contact_until = cltime + HANDOFF_CONTACT_FADE;
					self.alpha = 1;
					return TRUE;
				}
			}
			// The first sweep started clear. Keep only that anchor briefly;
			// never advance through an unconfirmed wall or moving brush.
			if (!self.handoff_hold_until)
				self.handoff_hold_until = cltime + HANDOFF_CONTACT_HOLD;
			return cltime < self.handoff_hold_until;
		}
		self.handoff_hold_until = 0;

		// The last trail point can be older than the last drawn point.
		if (self.trail_started)
		{
			traceline(self.trail_org, org, MOVE_NOMONSTERS, self);
			if (trace_startsolid || trace_allsolid || trace_fraction < 1)
				self.trail_org = org;
		}
	}

	setorigin(self, org);
	return TRUE;
}

// ==========================================================================
// Grappling hooks
//
// The server sends a hook as a projectile and leaves out the chain, which is
// drawn here between the hook and its owner.
// ==========================================================================

static entity	chain_link;

// Three links, a quarter, a half and three quarters of the way along.
void Projectile_DrawChain(vector from, vector to, float custom)
{
	if (chain_link == world)
		chain_link = spawn();

	if (chain_link.hook_custom != custom + 1)
	{
		setmodel(chain_link, custom ? "progs/bit.mdl" : "progs/spike.mdl");
		chain_link.hook_custom = custom + 1;
	}

	for (float i = 1; i <= 3; i++)
	{
		setorigin(chain_link, from + (to - from) * (i * 0.25));
		addentity(chain_link);
	}
}

/*
 * The chains of the hooks the server has sent. Our own is left out while it is
 * predicted; the prediction draws that one, see Hook_Draw.
 *
 * The server drops the chain of a hook that is pulling its owner once they are
 * close. Whether it pulls is not sent, so a hook that has stopped stands for
 * one that does.
 */
void Projectile_DrawChains(void)
{
	vector from, org;
	float own;

	for (entity e = world; (e = findfloat(e, is_hook, TRUE)); )
	{
		own = (player_playable && e.owner_num == player_localentnum);

		if (own && hook_predicting)
			continue;

		// the player is drawn where the replay has them; see move.qc
		from = pmove_org + move_view_shift;

		if (!own)
		{
			if (!(float)getentity(e.owner_num, GE_ACTIVE))
				continue;

			from = (vector)getentity(e.owner_num, GE_ORIGIN);
		}

		org = Projectile_LinearOrigin(e);

		if (e.s_velocity == '0 0 0' && vlen(org - from) <= HOOK_CHAIN_MIN)
			continue;

		Projectile_DrawChain(from, org, e.hook_custom);
	}
}

static float Projectile_PredrawHook(void)
{
	Projectile_MoveServerLinear();

	// In a player it has no model. Our own, while it is predicted, is drawn
	// from the prediction.
	if (!self.modelindex
		|| (hook_predicting && player_playable && self.owner_num == player_localentnum))
	{
		self.trail_org = self.origin;
		return PREDRAW_NEXT;
	}

	// it spins until it lands
	if (self.s_velocity != '0 0 0')
		self.angles = HOOK_SPIN * time;

	Projectile_EmitTrail();

	return PREDRAW_AUTOADD;
}

/*
 * With cl_r2g a rocket is drawn with the grenade's model. Only the drawing
 * changes: the entity keeps its own model, and so its trail and its light.
 */
static float Projectile_Draw(void)
{
	static float rocket_index, grenade_index;
	float index = self.modelindex;

	if (!autocvar_cl_r2g)
		return PREDRAW_AUTOADD;

	if (!rocket_index)
	{
		rocket_index = getmodelindex("progs/missile.mdl");
		grenade_index = getmodelindex("progs/grenade.mdl");
	}

	if (index != rocket_index || !grenade_index)
		return PREDRAW_AUTOADD;

	self.modelindex = grenade_index;
	addentity(self);
	self.modelindex = index;

	return PREDRAW_NEXT;
}

static float Projectile_Predraw(void)
{
	float view_dist;

	if (self.is_hook)
		return Projectile_PredrawHook();

	if (!self.modelindex)
		return PREDRAW_NEXT;

	// The player has seen it explode, and the server has yet to take it away.
	if (self.gone_off)
		return PREDRAW_NEXT;

	if (self.is_local)
	{
		if (!autocvar_cl_predict_projectiles)
			return PREDRAW_NEXT;

		if (!Projectile_MoveLocal())
		{
			remove(self);
			return PREDRAW_NEXT;
		}
	}
	else if (self.proj_kind == PROJ_GRENADE)
	{
		Projectile_MoveServerGrenade();
	}
	else
	{
		if (!Projectile_MoveServerLinear())
			return PREDRAW_NEXT;

		// No new trail or rocket light while the model is held at contact.
		if (self.handoff_contact_until || self.handoff_hold_until)
		{
			if (vlen(self.origin - getproperty(VF_ORIGIN)) < TOO_CLOSE_RADIUS)
				return PREDRAW_NEXT;
			return Projectile_Draw();
		}
	}

	// Level 2 traces the first few frames of flight; level 1 keeps to the events
	// worth noticing, so it stays readable while playing.
	if (autocvar_cl_predict_debug > 1)
	{
		if (self.debug_count < 5)
		{
			self.debug_count++;
			print(sprintf("proj: %s #%g at %s age %g\n",
			              self.is_local ? "local" : "server",
			              self.entnum, vtos(self.origin), Mover_Time() - self.s_time));
		}
	}

	if (self.owner_num != player_localentnum)
	{
		Projectile_EmitTrail();
	}
	else
	{
		// Our own projectile starts at the eye, where drawing it only flickers,
		// so the trail is carried along without it being drawn.
		view_dist = vlen(self.origin - getproperty(VF_ORIGIN));

		if (view_dist < TOO_CLOSE_RADIUS)
		{
			self.trail_org = self.origin;
			return PREDRAW_NEXT;
		}

		/*
		 * Nor does our own projectile trail until it is some way off. Without
		 * this program the trail starts where the server's entity is first seen,
		 * a frame and the shooter's latency into the flight; started at the
		 * muzzle, its first particles fill the view. Carried along until then,
		 * the trail starts out there with nothing laid back towards the eye,
		 * wherever it was seeded. Once started it stays so, for a grenade that
		 * bounces back.
		 */
		if (self.trail_started)
		{
			Projectile_EmitTrail();
		}
		else
		{
			self.trail_org = self.origin;
			self.trail_started = (view_dist >= TRAIL_OWN_START);
		}
	}

	if (self.modelflags & MF_ROCKET)
		Projectile_RocketLight();

	// most carry none of the server's effect bits
	if (self.sv_effects)
		Projectile_EffectLight();

	return Projectile_Draw();
}

// ==========================================================================
// Local (predicted) projectiles
// ==========================================================================

// from move.qc
float Move_Running(void);
vector Move_Origin(void);

/*
 * Where the shot an animation state fires leaves from, for a player at org,
 * and how fast it goes, as the server works them out. The input_* globals hold
 * the command that fires it.
 */
vector Projectile_Muzzle(float widx, float a, float predflags, vector org)
{
	vector off = Weapon_ProjectileOffset(widx, predflags, weapons[widx].anim[a].proj_off);

	makevectors(Weapon_AimAngles(widx, input_angles));

	org += v_right * off_x + v_forward * off_y;
	org_z += off_z;
	return org;
}

vector Projectile_LaunchVelocity(float widx, float a, float predflags)
{
	vector vel = weapons[widx].anim[a].proj_vel;

	makevectors(Weapon_AimAngles(widx, input_angles));

	return (v_right * vel_x + v_forward * vel_y + v_up * vel_z)
		* Weapon_ProjectileSpeedScale(widx, predflags);
}

/*
 * How long a shot fired on the command being replayed waits for the server's
 * copy of it: the round trip, which is as long as the commands the server has
 * yet to acknowledge took. The ping the server sends is no measure of that once
 * k_antilag_projectile_cap_ms caps it: the cap bounds how far a projectile is
 * caught up, not how long the answer takes.
 */
static float Projectile_RoundTrip(float ping)
{
	return max(ping, (clientcommandframe - servercommandframe) * input_timelength);
}

/*
 * Spawn the projectile an animation state fires, as it would have left the
 * player on the input frame being replayed.
 *
 * Returns true when the shot has been dealt with, so the replay does not keep
 * retrying it on later frames.
 */
float Projectile_SpawnLocal(float widx, float a, float frame, float ping,
                            float predflags, float clock)
{
	entity proj;
	vector org, vel;
	string mdl;
	float late;

	if (!autocvar_cl_predict_projectiles)
		return TRUE;

	/*
	 * The server says how far it advances our projectiles to make up for our
	 * latency. Where that is not at all, one drawn here would be ahead of
	 * where the server puts it by the whole of the round trip.
	 */
	if (!ping)
		return FALSE;

	mdl = weapons[widx].anim[a].proj_model;

	if (mdl == "")
		return FALSE;

	// from where the command left the player, as on the server; see Knock_Shot
	org = Move_Running() ? Move_Origin() : Pred_OriginForFrame(frame);
	org = Projectile_Muzzle(widx, a, predflags, org);
	vel = Projectile_LaunchVelocity(widx, a, predflags);

	proj = spawn();
	setmodel(proj, mdl);
	Projectile_TraceSkipNetwork(proj);
	proj.drawmask = MASK_ENGINE;
	proj.predraw = Projectile_Predraw;
	proj.is_local = TRUE;
	proj.owner_num = player_localentnum;
	proj.fire_clock = clock;
	proj.velocity = vel;
	proj.angles = vectoangles(vel);
	proj.sv_effects = Weapon_ProjectileEffects(widx, predflags);

	/*
	 * It lasts until the server's copy can arrive, and no longer: no player
	 * stops it, so one that has hit a player flies on until it gives up.
	 */
	proj.endtime = Mover_Time() + max(Projectile_RoundTrip(ping) + TRAIL_PERIOD, LOCAL_MIN_LIFETIME);

	/*
	 * The server advances the shot by our latency as it fires it, up to a
	 * limit, and ours is put where that has it now, so that the two meet. With
	 * a latency over the limit it would still be in the gun. It is shown
	 * leaving it all the same, a command further back than one that was just
	 * fired, and the server's takes it over from behind.
	 */
	late = max(ping + Pred_SinceRun(frame), -input_timelength);

	// The server advances a newly spawned missile by one frame before anyone
	// sees it, so it left the muzzle that long ago.
	proj.s_time = Mover_Time() - NEWMIS_STEP - late;

	Projectile_Classify(proj);

	if (proj.proj_kind == PROJ_GRENADE)
	{
		proj.sim_origin = org;
		proj.sim_angles = proj.angles;
		proj.sim_time = Mover_Time() - late;
		proj.angle_time = cltime;

		// Match that step so the arcs line up.
		Projectile_Bounce(proj, NEWMIS_STEP, TRUE);
		org = proj.sim_origin;
	}
	else
	{
		// Extrapolated from the muzzle rather than simulated.
		proj.s_origin = org;
		proj.s_velocity = vel;

		// what stands in the way of that step stops it on the server too
		traceline(org, org + vel * NEWMIS_STEP, MOVE_NOMONSTERS, proj);

		if (trace_startsolid || trace_fraction < 1)
		{
			Projectile_HitWorld(proj);
			remove(proj);
			return TRUE;
		}

		org += vel * NEWMIS_STEP;
	}

	setorigin(proj, org);
	proj.trail_org = org;

	if (autocvar_cl_predict_debug)
		print(sprintf("proj: predicted %s on frame %g\n", mdl, frame));

	return TRUE;
}

// ==========================================================================
// Hand-off
// ==========================================================================

// Where it is now, which is neither where it was last drawn nor where the
// server's packet has it.
static vector Projectile_OriginNow(entity e)
{
	entity oself = self;

	if (e.proj_kind != PROJ_GRENADE)
		return Projectile_LinearOrigin(e);

	self = e;
	Projectile_Advance(TRUE);
	self = oself;

	return e.sim_origin;
}

/*
 * A server projectile has arrived. If one of ours looks like the same shot,
 * carry our visual continuity onto the server's entity and drop ours. The
 * server entity always survives: the engine owns it.
 */
static void Projectile_TakeOver(entity server_proj, vector server_origin)
{
	entity best = world;
	vector diff, dir, local_org, smooth_from = '0 0 0', aside;
	float par, perp, dist, best_dist = 0, speed, ease;

	if (server_proj.owner_num != player_localentnum)
		return;

	for (entity e = world; (e = findfloat(e, is_local, TRUE)); )
	{
		if (e.owner_num != server_proj.owner_num)
			continue;
		if (e.modelindex != server_proj.modelindex)
			continue;
		if (Mover_Time() > e.endtime + 0.1)
			continue;

		local_org = Projectile_OriginNow(e);
		diff = server_origin - local_org;
		dist = vlen(diff);

		if (e.proj_kind == PROJ_GRENADE)
		{
			if (dist > HANDOFF_GRENADE_DIST)
				continue;
		}
		else if (dist > HANDOFF_DIST)
		{
			/*
			 * Further apart than we would like, but still on our flight line
			 * and only ahead or behind along it. That is latency, not a
			 * different shot.
			 */
			dir = normalize(e.velocity);
			par = diff * dir;
			perp = vlen(diff - dir * par);

			if (perp >= HANDOFF_PERP || fabs(par) > HANDOFF_PHASE)
				continue;
		}

		if (best == world || dist < best_dist)
		{
			best = e;
			best_dist = dist;
			smooth_from = local_org;
		}
	}

	if (best == world)
		return;

	speed = max(1, vlen(best.velocity));
	ease = bound(HANDOFF_MIN_TIME, best_dist / speed * HANDOFF_EASE_FACTOR,
	             HANDOFF_MAX_TIME);

	// Continue the trail from where ours had reached, and walk the rendered
	// position across to the server's over the easing window.
	server_proj.trail_org = best.trail_org;
	server_proj.trail_time = best.trail_time;
	server_proj.trail_started = best.trail_started;

	server_proj.handoff_from = cltime;
	server_proj.handoff_delta = server_origin - smooth_from;

	/*
	 * A kick that had yet to reach us when we fired puts the server's shot on
	 * another line than ours. Eased across to it, a projectile that flies
	 * straight would be seen to curve, and its trail with it. So it goes over
	 * at once, and the trail carries on along the server's line.
	 */
	if (best.proj_kind != PROJ_GRENADE)
	{
		dir = normalize(best.velocity);
		aside = server_proj.handoff_delta - dir * (server_proj.handoff_delta * dir);

		if (vlen(aside) >= HANDOFF_PERP)
		{
			server_proj.handoff_delta -= aside;
			server_proj.trail_org += aside;
		}

		// Smoothstep peaks at 1.5 times the average correction. Extending
		// the window to 12 flight times targets 7/8 speed until the cap.
		// Keep the original drawing path when the window does not grow.
		par = server_proj.handoff_delta * dir;
		if (autocvar_cl_predict_projectiles && (best.modelflags & MF_ROCKET) && par < 0)
		{
			float extended = min(0.6, -12 * par / speed);
			if (extended > ease)
			{
				ease = extended;
				server_proj.handoff_guard = TRUE;

				// A static wall inside the extended window calls for a linear
				// approach. Use a single deadline so no smoothstep offset can
				// return once the linear correction has reached zero.
				traceline(server_origin, server_origin + server_proj.s_velocity * ease,
				          MOVE_NOMONSTERS, server_proj);
				if (!trace_startsolid && !trace_allsolid && trace_fraction > 0
					&& trace_fraction < 1 && trace_ent == world && !trace_networkentity)
				{
					server_proj.handoff_linear = TRUE;
					ease = min(ease, -8 * par / speed);
				}
			}
		}
	}

	server_proj.handoff_until = cltime + ease;
	remove(best);

	if (autocvar_cl_predict_debug)
		print(sprintf("proj: took over, %g units out, easing %gs\n", best_dist, ease));
}

// ==========================================================================
// Parsing
// ==========================================================================

void Projectile_Parse(float isnew)
{
	float sendflags = readbyte();
	vector spawn_org, here;
	float had_origin = FALSE, trail_from_muzzle = FALSE;
	float appearing;
	string model;

	if (isnew)
	{
		self.drawmask = MASK_ENGINE;
		self.predraw = Projectile_Predraw;
		self.is_local = FALSE;
		Projectile_TraceSkipNetwork(self);
	}

	/*
	 * A projectile appears with the update that brings its model and its
	 * owner. That is the first one the server sends, but not always the first
	 * to arrive. When that packet is lost the server goes on sending what
	 * changes, such as where a grenade is on every frame, and sends all of it
	 * again only when it learns of the loss. Until then there is nothing to
	 * draw, and nothing to tell whose it is.
	 */
	appearing = (!self.introduced && (sendflags & PROJECTILE_MODEL)
	             && (sendflags & PROJECTILE_OWNER));

	// before the model is read: what it is decides how that is classified
	if (sendflags & PROJECTILE_HOOK)
		self.is_hook = TRUE;

	if (sendflags & PROJECTILE_ORIGIN)
	{
		self.s_origin = Read_Coords();
		self.s_velocity = Read_Coords();
		self.s_time_before = self.s_time;
		self.s_time = readfloat();
		had_origin = TRUE;
	}

	if (sendflags & PROJECTILE_MODEL)
	{
		// Set the model by name so its flags come with it; those tell us
		// whether this is a rocket or a grenade.
		model = modelnameforindex(readshort());
		setmodel(self, model);
		self.sv_effects = readshort();

		// A hook in a player has no model; its chain is still the one it had.
		if (self.is_hook && model != "")
			self.hook_custom = (model == "progs/star.mdl");

		Projectile_Classify(self);
	}

	if (sendflags & PROJECTILE_ANGLES)
		self.angles = [readangle(), readangle(), readangle()];

	if (sendflags & PROJECTILE_OWNER)
		self.owner_num = readshort();

	if (sendflags & PROJECTILE_SPAWN_ORIGIN)
	{
		spawn_org = Read_Coords();
		self.s_spawn_origin = spawn_org;

		/*
		 * Start the trail at the muzzle, but only when that is plausibly where
		 * this projectile came from: no further back than it flies in the time
		 * the server can have advanced it by before it is first sent. That is
		 * its first move, the catch-up for its shooter's latency, which
		 * k_antilag_projectile_cap_ms can set as high as 255 ms, and the frames
		 * until the send.
		 */
		if (appearing
			&& vlen(spawn_org - self.s_origin) < vlen(self.s_velocity) * TRAIL_SEED_TIME)
		{
			self.trail_org = spawn_org;
			trail_from_muzzle = TRUE;
		}
	}

	if (sendflags & PROJECTILE_CLOCKS)
	{
		self.fire_clock = readfloat();
		self.explode_time = readfloat();
	}

	if (self.proj_kind == PROJ_GRENADE && had_origin)
	{
		// Re-seat the simulation on every correction; see Projectile_MoveServerGrenade.
		Projectile_SeatGrenade(self, self);

		if (appearing)
		{
			self.sim_angles = self.angles;
			self.angle_time = cltime;
		}
	}

	// Everything from here is about a projectile appearing.
	if (!appearing)
	{
		if (isnew && autocvar_cl_predict_debug)
		{
			print(sprintf("proj: server #%g is here before its model and owner\n",
			              self.entnum));
		}

		return;
	}

	self.introduced = TRUE;

	if (autocvar_cl_predict_debug)
	{
		print(sprintf("proj: server #%g model %g owner %g\n",
		              self.entnum, self.modelindex, self.owner_num));
	}

	here = Projectile_OriginNow(self);

	setorigin(self, here);

	if (!trail_from_muzzle)
		self.trail_org = here;

	// A hook is not taken over from a prediction: ours is predicted afresh on
	// every frame, and this one is not drawn while it is. Its number tells the
	// server's sounds for it from any other.
	if (self.is_hook)
	{
		if (self.owner_num == player_localentnum)
			hook_own_entnum = self.entnum;

		return;
	}

	Projectile_TakeOver(self, here);
}
