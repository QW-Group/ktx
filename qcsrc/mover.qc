/*
 * Plats and doors, moved on the client's clock.
 *
 * With k_csqc_movers 1, on a server that runs the antilag the rest of this
 * program goes with, the server no longer sends them to us as entities. It
 * says where one is, where it is going and the server time it gets there, and
 * says it again whenever that changes: when it sets off, turns back or
 * arrives, and while something holds it up. In between it goes in a straight
 * line at an even speed, which is all a plat or a door does, so it can be put
 * where it is at any server time instead of where the last packet had it.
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
 * Every trace of ours stops on one too, those that see the world alone among
 * them (TRACE_WORLD_ONLY): they leave out the entities the server sends, and
 * these are ours.
 */

.float	is_mover;		// a plat or a door the server handed to us
.vector	mover_from;		// where it is at mover_t0, and before
.vector	mover_to;		// where it is at mover_t1, and after
.float	mover_t0;		// server times
.float	mover_t1;

static float	mover_any;		// the server has handed at least one over; as of Mover_Frame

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
}

// Where a mover is at server time t.
vector Mover_OriginAt(entity e, float t)
{
	// A state can arrive stamped a little ahead of `time`; see s_time in
	// projectiles.qc. Until then the mover is where the state starts.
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
		// read in the order the server wrote them; see Projectile_ReadVector
		self.mover_from = [readcoord(), readcoord(), readcoord()];
		self.mover_to = [readcoord(), readcoord(), readcoord()];
		self.mover_t0 = readfloat();
		self.mover_t1 = readfloat();

		if (autocvar_cl_predict_debug)
		{
			print(sprintf("mover: #%g from %s to %s in %gs\n", self.entnum,
			              vtos(self.mover_from), vtos(self.mover_to), self.mover_t1 - self.mover_t0));
		}
	}

	// where it is by the clock of the last frame; Mover_Frame moves it on
	setorigin(self, Mover_OriginAt(self, mover_clock_have ? mover_now : time));
}

/*
 * Where the replay starts a player from, whom the server has standing at org.
 *
 * The server had them on a plat or a door where it had that as it sent the
 * packet. Here it is where the clock has it on this frame: up to a packet's
 * worth of its way further on, and a little more or less as the clock is
 * taken evenly. Started from where the server had them, the player would be a
 * little inside one that rises, where the physics holds them fast, or a
 * little above one that sinks, where it has them fall. So they are set down
 * on it where it is here, and the replay moves them over the commands the
 * server has not run with it there, as the engine would with one the server
 * sent.
 *
 * Only onto one of ours that is the first thing under them, within
 * MOVER_SEAT_REACH up or down; the caller asks for a player the server has on
 * the ground.
 */
const float MOVER_SEAT_REACH	= 16;

vector Mover_Seat(vector org, entity pass)
{
	vector pmins = '-16 -16 -24', pmaxs = '16 16 32';
	vector lo, hi;
	entity e;
	float up;

	// one near enough to be stood on, before anything is traced
	for (e = world; (e = findfloat(e, is_mover, TRUE)); )
	{
		lo = e.origin + e.mins;
		hi = e.origin + e.maxs;

		if (org_x + 16 < lo_x || org_x - 16 > hi_x || org_y + 16 < lo_y || org_y - 16 > hi_y)
			continue;

		if (org_z + 32 + MOVER_SEAT_REACH < lo_z || org_z - 24 - MOVER_SEAT_REACH > hi_z)
			continue;

		break;
	}

	if (e == world)
		return org;

	// Let down onto it from above. From less high where there is no room, as
	// under a low ceiling; that reaches less far into one that rises.
	for (up = MOVER_SEAT_REACH; up >= 2; up = up * 0.5)
	{
		tracebox(org + [0, 0, up], pmins, pmaxs, org - [0, 0, MOVER_SEAT_REACH], MOVE_NOMONSTERS, pass);

		if (!trace_startsolid)
			break;
	}

	if (trace_startsolid || trace_fraction == 1 || !trace_ent.is_mover)
		return org;

	return trace_endpos;
}

/*
 * The plat or door of ours that e stands on, as the engine's player physics
 * left it, or world. The physics says only that they are on the ground, so
 * what is under them is found as it finds it: the first thing within a unit
 * below.
 */
entity Mover_Ridden(entity e)
{
	if (!mover_any || !(e.flags & FL_ONGROUND))
		return world;

	tracebox(e.origin, e.mins, e.maxs, e.origin - '0 0 1', MOVE_NOMONSTERS, e);

	if (trace_startsolid || trace_fraction == 1 || !trace_ent.is_mover)
		return world;

	return trace_ent;
}

/*
 * Every mover is put where it is now before anything traces or is drawn,
 * whatever else is predicted: the server no longer moves them for us.
 */
void Mover_Frame(void)
{
	mover_now = Mover_Clock();
	mover_any = FALSE;

	for (entity e = world; (e = findfloat(e, is_mover, TRUE)); )
	{
		setorigin(e, Mover_OriginAt(e, mover_now));
		mover_any = TRUE;
	}
}
