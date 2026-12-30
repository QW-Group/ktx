/*
 * Plats, doors and trains, moved on the client's clock.
 *
 * The server does not send them to us as entities. It says where one is,
 * where it is going and the server time it gets there, and says it again
 * whenever that changes: when it sets off, turns back or arrives, and while
 * something holds it up. In between it goes in a straight line at an even
 * speed, which is all a plat or a door does, and all a train does between two
 * of its corners, so it can be put where it is at any server time instead of
 * where the last packet had it.
 *
 * Each is an entity of ours with its brush model of the map, solid as it is on
 * the server. The player's movement stands on it and is stopped by it in the
 * engine's player physics, runstandardplayerphysics, which collides with the
 * solid brush entities of a csprogs.
 *
 * Only that physics knows of them. The engine's own prediction of the player
 * does not: to it a lift of ours is not there, and a player on one falls for
 * as long as their commands are on the way to the server, by more the further
 * away it is. The player is drawn where the replay has them, and that moves
 * them with this physics; see move.qc.
 *
 * Every trace of ours stops on one too, those that leave out the entities the
 * server sends among them (TRACE_SKIP_NETWORK): these are ours.
 */

.float	is_mover;		// a plat, a door or a train the server handed to us
.vector	mover_from;		// where it is at mover_t0, and before
.vector	mover_to;		// where it is at mover_t1, and after
.float	mover_t0;		// server times
.float	mover_t1;
/*
 * Most movers are at the end of their way at most times, and one that has been
 * put there has nothing more to be done to it until the server says where it
 * goes next. This is mover_run for one that has, and 0 for one that has not.
 */
.float	mover_rest;
.entity	replay_next;	// brushes repositioned for this replay
static entity replay_movers;
.float	mover_held;		// how long the player has held it up in this replay

static float	mover_replay_time;	// the server time the replay has them at
static float	mover_arrival;	// last arrival among the movers on this frame
static float	mover_any;		// the server has handed at least one over; as of Mover_Frame
static float	mover_run;		// counts the times the clock has gone back; see Mover_Frame

/*
 * The clock the movers go by.
 *
 * `time` is the server's clock as the engine has it, and the engine puts it
 * right as packets arrive: ezQuake sets it to each packet's own time and counts
 * on from there, and FTE steers it between the last two. So it moves with when
 * a packet happens to turn up, a few milliseconds this way or that, and a mover
 * put where it is at `time` shakes by as much. The view does not: it goes by
 * the player's own commands, which is why a lift drawn from the server's
 * updates shakes under a player whose ride is smooth.
 *
 * The movers go by cltime instead, which runs evenly, moved on by how far the
 * server's clock is ahead of it; that is taken over half a second or so, which
 * leaves nothing of a packet's timing. A jump in it, as when the map starts, is
 * taken at once, and so is all of it while the game is paused and the server's
 * clock stands still.
 */
const float MOVER_CLOCK_SMOOTH	= 0.5;	// seconds the server's clock is taken over
const float MOVER_CLOCK_JUMP	= 0.1;	// further out than this is no packet's timing

static float mover_clock_have;
static float mover_clock_ahead;		// how far the server's clock is ahead of cltime
static float mover_clock_cltime;	// cltime on the last frame
static float mover_now;				// the server time the movers are at on this frame

// Once a frame: the server time the movers are put at.
static float Mover_Clock(void)
{
	float ahead = time - cltime;
	float frame = cltime - mover_clock_cltime;

	if (!mover_clock_have || !frametime || fabs(ahead - mover_clock_ahead) > MOVER_CLOCK_JUMP)
		mover_clock_ahead = ahead;
	else
		mover_clock_ahead += (ahead - mover_clock_ahead) * bound(0, frame / MOVER_CLOCK_SMOOTH, 1);

	mover_clock_have = TRUE;
	mover_clock_cltime = cltime;

	return cltime + mover_clock_ahead;
}

void Mover_Init(void)
{
	mover_clock_have = FALSE;
	mover_run = 1;
}

// The server's time now, by that clock.
float Mover_Time(void)
{
	return mover_clock_have ? cltime + mover_clock_ahead : time;
}

// Where a mover is at server time t.
vector Mover_OriginAt(entity e, float t)
{
	// The clock is taken evenly, so it can be a little short of the time a
	// state that has just arrived starts at. Until then the mover is there.
	if (t <= e.mover_t0)
		return e.mover_from;
	if (t >= e.mover_t1)
		return e.mover_to;

	return e.mover_from + (e.mover_to - e.mover_from) * ((t - e.mover_t0) / (e.mover_t1 - e.mover_t0));
}

void Mover_Parse(float isnew)
{
	float sendflags = readbyte();

	if (isnew)
	{
		self.is_mover = TRUE;
		self.drawmask = MASK_ENGINE;
	}

	if (sendflags & MOVER_MODEL)
	{
		// before the model, which links it into the world as what it is
		self.solid = SOLID_BSP;
		setmodelindex(self, readshort());
	}

	if (sendflags & MOVER_MOVE)
	{
		// as floats, so that it is here where the server has it
		self.mover_from = Read_Floats();
		self.mover_to = Read_Floats();
		self.mover_t0 = readfloat();
		self.mover_t1 = readfloat();

		if (autocvar_cl_predict_debug)
		{
			print(sprintf("mover: #%g from %s to %s in %gs\n", self.entnum,
			              vtos(self.mover_from), vtos(self.mover_to), self.mover_t1 - self.mover_t0));
		}
	}

	// where it is by the clock of the last frame; Mover_Frame moves it on
	setorigin(self, Mover_OriginAt(self, Mover_Time()));
	self.mover_rest = 0;
}

// A settled grenade has no velocity of its own. Carry its last sample
// from the brush's position then to the position used for this frame.
vector Mover_GrenadeOrigin(entity grenade)
{
	vector org = grenade.s_origin;

	for (entity m = world; (m = findfloat(m, is_mover, TRUE)); )
	{
		if (m.mover_t0 == m.mover_t1)
			continue;

		vector at = org + m.origin - Mover_OriginAt(m, grenade.s_time);
		vector relative = at - m.origin;
		if (relative_x < m.mins_x || relative_x > m.maxs_x
			|| relative_y < m.mins_y || relative_y > m.maxs_y
			|| relative_z < m.mins_z - 1 || relative_z > m.maxs_z + 1)
			continue;

		traceline(at + '0 0 1', at - '0 0 1', MOVE_NOMONSTERS, grenade);
		if (!trace_startsolid && trace_ent == m && trace_plane_normal_z > 0.7)
			return at;
	}

	return org;
}

// The mover of ours that has this entity number, or world for 0 or none.
static entity Mover_Numbered(float num)
{
	entity e;

	if (!num)
		return world;

	for (e = world; (e = findfloat(e, is_mover, TRUE)); )
	{
		if (e.entnum == num)
			return e;
	}

	return world;
}

/*
 * Where the replay starts a player from, whom the server has standing at org.
 *
 * The server says which mover of ours it had them on, ride, and where it had
 * that as it sent the packet, rode. Here it is where the clock has it on this
 * frame: up to a packet's worth of its way further on, and a little more or
 * less as the clock is taken evenly. Started from where the server had them,
 * the player would be a little inside one that rises, where the physics holds
 * them fast, or a little above one that sinks, where it has them fall; and a
 * rider would trail a train by a packet's worth of its way, more or less with
 * each packet. So they are brought on by as far as it has gone since, sideways
 * as well as up or down, and then set down on it. Where they stood and where
 * it was both come as floats, so they are as far along it here as the server
 * had them, and not an eighth of a unit this way or that with each packet. The
 * replay moves them over the commands the server has not run with it there, as
 * the engine would with one the server sent.
 *
 * Where that would carry them into something, the server leaves them behind,
 * and they start where it had them. They are set down only onto one of ours
 * that is the first thing under them, within MOVER_SEAT_REACH up or down; the
 * caller asks for a player the server has on the ground.
 */
const float MOVER_SEAT_REACH	= 16;

vector Mover_Seat(vector org, float ride, vector rode, entity pass)
{
	vector pmins = '-16 -16 -24', pmaxs = '16 16 32';
	vector at = org;
	vector plo, phi, lo, hi;
	entity e;
	float up;

	// brought on by as far as the one they stood on has gone since
	e = Mover_Numbered(ride);

	if (e != world)
		at = org + e.origin - rode;

	// their box there, and as far over and under it as they are let down
	plo = at + pmins;
	phi = at + pmaxs;
	plo_z -= MOVER_SEAT_REACH;
	phi_z += MOVER_SEAT_REACH;

	// one near enough to be stood on, before anything is traced
	for (e = world; (e = findfloat(e, is_mover, TRUE)); )
	{
		lo = e.origin + e.mins;
		hi = e.origin + e.maxs;

		if (phi_x < lo_x || plo_x > hi_x || phi_y < lo_y || plo_y > hi_y)
			continue;

		if (phi_z < lo_z || plo_z > hi_z)
			continue;

		break;
	}

	if (e == world)
		return at;

	// Let down onto it from above. From less high where there is no room, as
	// under a low ceiling; that reaches less far into one that rises.
	for (up = MOVER_SEAT_REACH; up >= 2; up = up * 0.5)
	{
		tracebox(at + [0, 0, up], pmins, pmaxs, at - [0, 0, MOVER_SEAT_REACH], MOVE_NOMONSTERS, pass);

		if (!trace_startsolid)
			break;
	}

	// carried into something, where the server leaves them behind
	if (trace_startsolid)
		return org;

	if (trace_fraction == 1 || !trace_ent.is_mover)
	{
		// Stopped above where they were carried to, on a step or a ledge in the
		// way. A unit above is still level: a trace stops 1/32 short.
		if (trace_endpos_z > at_z + 1)
			return org;

		return at;
	}

	return trace_endpos;
}

/*
 * The plat, door or train of ours that e stands on, as the engine's player
 * physics left it, or world. The physics says only that they are on the
 * ground, so what is under them is found as it finds it: the first thing
 * within a unit below.
 *
 * Two can be under them at once, as the halves of a door that meet under them,
 * and which of those the trace meets first goes by the order the engine holds
 * them in, not by the server's. The server carries them with the one it has
 * them on, ride, so that is the one they stand on whenever it is under them as
 * well.
 */
entity Mover_Ridden(entity e, float ride)
{
	vector plo, phi, lo, hi;
	entity traced, held;

	if (!mover_any || !(e.flags & FL_ONGROUND))
		return world;

	tracebox(e.origin, e.mins, e.maxs, e.origin - '0 0 1', MOVE_NOMONSTERS, e);

	if (trace_startsolid || trace_fraction == 1 || !trace_ent.is_mover)
		return world;

	traced = trace_ent;
	held = Mover_Numbered(ride);

	if (held == world || held == traced)
		return traced;

	// the one the server has them on, where it is under them as well
	plo = e.origin + e.mins;
	phi = e.origin + e.maxs;
	lo = held.origin + held.mins;
	hi = held.origin + held.maxs;

	if (phi_x < lo_x || plo_x > hi_x || phi_y < lo_y || plo_y > hi_y)
		return traced;

	if (fabs(hi_z - plo_z) > 2)
		return traced;

	return held;
}

/*
 * Every mover is put where it is now before anything traces or is drawn,
 * whatever else is predicted: the server no longer moves them for us. One at
 * the end of its way is there for as long as the clock goes forward, and is
 * put there once; see mover_rest.
 */
void Mover_Frame(void)
{
	float now = Mover_Clock();

	if (now < mover_now)
		mover_run++;

	mover_now = now;
	mover_any = FALSE;
	mover_arrival = 0;

	for (entity e = world; (e = findfloat(e, is_mover, TRUE)); )
	{
		mover_any = TRUE;
		mover_arrival = max(mover_arrival, e.mover_t1);

		if (e.mover_rest == mover_run)
			continue;

		setorigin(e, Mover_OriginAt(e, now));

		// there by both of the tests that Mover_OriginAt makes
		if (now >= e.mover_t1)
		{
			if (now > e.mover_t0)
				e.mover_rest = mover_run;
		}
	}
}

/*
 * The replay's commands run on the server one after another as they reach it,
 * and the movers go on meanwhile. For a player who is on none of them each is
 * put where it is as the command runs, or one that is on its way off would
 * still be in the way of commands the server runs once it has gone.
 *
 * One that comes to where the player is takes them along by as far as it went,
 * and so does one they have come to stand on. Where there is no room for them
 * it is held up: it stays where it was, and goes on from there with the next
 * command. Put on its way all the same it would end up around the player, and
 * the physics would lift them out of it a step with every command. See SV_Push
 * in the server.
 */
void Mover_ReplayTo(float t, entity e)
{
	entity m, ride = world;
	float checked = FALSE;
	vector to, went, from, was;
	float step = t - mover_replay_time;

	mover_replay_time = t;

	for (m = replay_movers; m; m = m.replay_next)
	{
		to = Mover_OriginAt(m, t - m.mover_held);

		if (to == m.origin)
			continue;

		if (!checked)
		{
			ride = Mover_Ridden(e, 0);
			checked = TRUE;
		}

		was = m.origin;
		went = to - was;
		from = e.origin;
		setorigin(m, to);

		if (m != ride)
		{
			if (from_x + 16 <= to_x + m.mins_x || from_x - 16 >= to_x + m.maxs_x
				|| from_y + 16 <= to_y + m.mins_y || from_y - 16 >= to_y + m.maxs_y
				|| from_z + 32 <= to_z + m.mins_z || from_z - 24 >= to_z + m.maxs_z)
			{
				continue;
			}

			tracebox(from, e.mins, e.maxs, from, MOVE_NOMONSTERS, e);

			if (!trace_startsolid)
				continue;
		}

		tracebox(from + went, e.mins, e.maxs, from + went, MOVE_NOMONSTERS, e);

		if (!trace_startsolid)
		{
			setorigin(e, from + went);
			continue;
		}

		// left behind by the one they stand on, if that is clear of them
		tracebox(from, e.mins, e.maxs, from, MOVE_NOMONSTERS, e);

		if (trace_startsolid)
		{
			setorigin(m, was);
			m.mover_held += step;
		}
	}
}

// Nothing moves during the replay if all brushes had arrived at its start.
float Mover_Active(float start)
{
	return mover_any && (start < mover_arrival || mover_now < mover_arrival);
}

// The movers are put where they are at server time t, taking nobody along.
void Mover_PutAt(float t)
{
	replay_movers = world;
	for (entity m = world; (m = findfloat(m, is_mover, TRUE)); )
	{
		if (m.mover_rest == mover_run && !m.mover_held && t >= m.mover_t1)
			continue;
		m.replay_next = replay_movers;
		replay_movers = m;
		m.mover_rest = 0;
		m.mover_held = 0;
		setorigin(m, Mover_OriginAt(m, t));
	}

	mover_replay_time = t;
}

/*
 * The server never leaves the player inside a mover, so one that has them
 * inside it as the replay starts is not as far on as it is taken to be: the
 * packet's time is later than that of the frame the movers were last moved in,
 * or something held the mover up in that frame, which the server only tells of
 * in the next. It is taken back along its way until they are clear of it, and
 * goes on from there. Left inside, the physics would hold them fast or lift
 * them out a step with every command.
 */
const float MOVER_BACK_MAX	= 0.04;		// further back than this it is something else
const float MOVER_BACK_STEP	= 0.001;

void Mover_ReplayClear(entity e)
{
	entity m;

	for (float back = MOVER_BACK_STEP; back <= MOVER_BACK_MAX; back += MOVER_BACK_STEP)
	{
		tracebox(e.origin, e.mins, e.maxs, e.origin, MOVE_NOMONSTERS, e);
		m = trace_ent;

		if (!trace_startsolid || !m.is_mover)
			return;

		// An overlap can require backing up a brush already at rest.
		if (m.mover_rest == mover_run)
		{
			m.replay_next = replay_movers;
			replay_movers = m;
			m.mover_rest = 0;
		}
		m.mover_held += MOVER_BACK_STEP;
		setorigin(m, Mover_OriginAt(m, mover_replay_time - m.mover_held));
	}
}

// Where this brush will be drawn once the replay is over.
vector Mover_DrawOrigin(entity m)
{
	return Mover_OriginAt(m, mover_now);
}

// And back where they are on this frame.
void Mover_ReplayEnd(void)
{
	for (entity m = replay_movers; m; m = m.replay_next)
	{
		m.mover_held = 0;
		setorigin(m, Mover_OriginAt(m, mover_now));
	}
}
