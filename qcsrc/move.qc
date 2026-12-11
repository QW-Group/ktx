/*
 * The player's own movement, replayed.
 *
 * The engine predicts the player from the commands the server has not seen
 * yet, and knows nothing of what the server does to them between those
 * commands, such as a grappling hook's pull. Where that can be predicted, the
 * player's movement is replayed here over the same commands, from where the
 * server had them after the last command it ran: once as the engine moves them,
 * and once with what was done to them. The engine has the first of those
 * already; the view is shifted by the difference between the two, which is
 * nothing at all until something is done.
 *
 * The two are the same until then, so only one of them is moved, and the other
 * starts from it the first time something is done to the player. Moving a
 * player is not cheap: in ezQuake each move sets the engine's own movement
 * state aside and back again, and gathers everything the player could run
 * into.
 */

/*
 * Where the server had the player after the last command it ran, and which
 * command that was: the one servercommandframe named as it arrived.
 */
static float	base_have;			// one has arrived
static float	base_frame;
static float	base_flags;			// MOVEINFO_*
static vector	base_org;
static vector	base_vel;
static float	base_kick_scale;	// what the server scales the player's knockback by

/*
 * The player's own splashes that the server has yet to apply, as many as the
 * count can say: when each was fired and when it is due, both on the weapon
 * clock, and where it went off. They are kept in arrays of their own, not in
 * an array of structs: version 6 bytecode stores only the first component of
 * a vector into one of those at an index known at run time.
 */
static float	base_splashes;		// how many are in use
static float	base_splash_fired[MOVEINFO_SPLASH_MASK];
static float	base_splash_due[MOVEINFO_SPLASH_MASK];
static vector	base_splash_org[MOVEINFO_SPLASH_MASK];

static entity	sim_plain;		// the player as the engine predicts them
static entity	sim_modded;		// the player with what was done to them
static float	sim_running;	// the player is being moved in this replay
static float	sim_forked;		// sim_modded has been moved apart from sim_plain
static float	sim_applied;	// something has been done to the player in this replay
static float	sim_stale;		// they were to be moved, from a base this replay cannot use
static float	replay_from;	// the command the replay starts after

/*
 * The replay moves in whole commands, and the view does not: ezQuake draws the
 * player on their way from where the command before the newest left them to
 * where the newest does. A shift that jumped a command at a time would shake
 * against that view, so it is moved on the same way between the same two.
 */
static float	move_cmd_frame;		// the newest command, and when it was first seen
static float	move_cmd_time;
static float	move_cmd_len;		// how long it runs for
static float	move_cmd_have;		// it has been replayed this view frame

/*
 * What the shift comes to is kept from the first view of each command, and the
 * view moves to it from wherever it had got to. ezQuake predicts the player
 * once per command, from the server's state as it was then, and draws them
 * between that and the one before. The shift has to be the one that goes with
 * that state: when the server takes over a command's pull, the engine's player
 * jumps on by it and what is added here drops by as much, and those two have to
 * happen together or the view jumps back and forth, most of all as the pull
 * begins and each command adds the most.
 */
static float	shift_cmd_frame;	// the command shift_to was worked out on
static vector	shift_from;
static vector	shift_to;
static vector	shift_shown;		// what the view was moved by on the last frame

/*
 * For cl_predict_debug: where the replay last had the player after each
 * command, with what was done to them, while something was. Once the server
 * has run the command too, the difference from where it put them is how far
 * the view has to be put right.
 */
static vector	check_org[PRED_BACKUP];
static vector	check_vel[PRED_BACKUP];
static float	check_frame[PRED_BACKUP];	// the command a slot holds, or -1

/*
 * While a hook pulls the player, every command is one the server takes over,
 * so cl_predict_debug 1 tells only of the first of a run of them, and 2 of
 * each. A run ends with a base for a command the replay did nothing to.
 */
static float	check_run;

void Move_Init(void)
{
	sim_plain = spawn();
	sim_modded = spawn();

	base_have = FALSE;

	for (float i = 0; i < PRED_BACKUP; i++)
		check_frame[i] = -1;
}

static vector Move_ReadCoords(void)
{
	vector v;

	v_x = readcoord();
	v_y = readcoord();
	v_z = readcoord();
	return v;
}

static vector Move_ReadFloats(void)
{
	vector v;

	v_x = readfloat();
	v_y = readfloat();
	v_z = readfloat();
	return v;
}

// The server has run a command the replay had moved the player apart on.
static void Move_TakenOver(void)
{
	float slot = base_frame & PRED_MASK;

	if (check_frame[slot] != base_frame)
	{
		check_run = FALSE;
		return;
	}

	// the same state can arrive again
	check_frame[slot] = -1;

	if (check_run && autocvar_cl_predict_debug < 2)
		return;

	check_run = TRUE;

	print(sprintf("move: server took over at frame %g, off by %g units, %g u/s\n",
	              base_frame, vlen(base_org - check_org[slot]),
	              vlen(base_vel - check_vel[slot])));
}

void Move_Parse(float isnew)
{
	base_flags = readbyte();
	base_org = Move_ReadCoords();
	base_vel = Move_ReadCoords();
	base_kick_scale = 1;

	if (base_flags & MOVEINFO_SCALE)
		base_kick_scale = readfloat();

	base_splashes = (base_flags >> MOVEINFO_SPLASH_SHIFT) & MOVEINFO_SPLASH_MASK;

	for (float i = 0; i < base_splashes; i++)
	{
		base_splash_fired[i] = readfloat();
		base_splash_due[i] = readfloat();
		base_splash_org[i] = Move_ReadFloats();
	}

	// The replay starts after the command this accounts for; see WeaponState_Parse.
	base_frame = servercommandframe;
	base_have = TRUE;

	if (autocvar_cl_predict_debug)
		Move_TakenOver();
}

/*
 * What the server scales the kick of the player's own splash by; 0 where that
 * is left to it. And the splashes of the player's own that it holds for their
 * clock, as it last sent them; see knock.qc.
 */
float Move_KickScale(void)
{
	return base_kick_scale;
}

float Move_SplashCount(void)
{
	return base_splashes;
}

float Move_SplashFired(float i)
{
	return base_splash_fired[i];
}

float Move_SplashDue(float i)
{
	return base_splash_due[i];
}

vector Move_SplashOrigin(float i)
{
	return base_splash_org[i];
}

// Every view frame, whether or not anything is replayed in it.
void Move_FrameBegin(void)
{
	shift_shown = move_view_shift;

	if (clientcommandframe != move_cmd_frame)
	{
		move_cmd_frame = clientcommandframe;
		move_cmd_time = cltime;
	}

	move_view_shift = '0 0 0';
}

// A replay of the commands after this one is about to start.
void Move_ReplayBegin(float frame)
{
	replay_from = frame;
	sim_running = FALSE;
	sim_forked = FALSE;
	sim_applied = FALSE;
	sim_stale = FALSE;
	move_cmd_have = FALSE;
}

static void Move_SimStart(entity e)
{
	setsize(e, '-16 -16 -24', '16 16 32');
	setorigin(e, base_org);
	e.velocity = base_vel;
	e.flags = (base_flags & MOVEINFO_ONGROUND) ? FL_ONGROUND : 0;
	e.pmove_flags = (base_flags & MOVEINFO_JUMPHELD) ? PMF_JUMP_HELD : 0;
	e.movetype = MOVETYPE_WALK;
	e.solid = SOLID_NOT;
	// the physics leaves out of its way the player whose number this is
	e.entnum = player_localentnum;
}

// Whether the base is the one for this replay; see Move_Start.
float Move_CanStart(void)
{
	return base_have && base_frame == replay_from;
}

/*
 * Something in this replay may do something to the player, so they are moved
 * from the base. That has to be the state after the very command the replay
 * starts after, or the replay would run some commands twice or leave some out;
 * from any other the player is not moved, and the view holds on to the shift it
 * had rather than drop it (see Move_ReplayEnd).
 */
void Move_Start(void)
{
	if (sim_running)
		return;

	if (!Move_CanStart())
	{
		sim_stale = TRUE;
		return;
	}

	Move_SimStart(sim_plain);
	Move_SimStart(sim_modded);
	sim_running = TRUE;
}

// Whether the player is being moved in this replay.
float Move_Running(void)
{
	return sim_running;
}

/*
 * Where the player is and how fast they are going, with what has been done to
 * them, as far as the replay has got.
 */
vector Move_Origin(void)
{
	if (sim_forked)
		return sim_modded.origin;

	return sim_plain.origin;
}

vector Move_Velocity(void)
{
	if (sim_forked)
		return sim_modded.velocity;

	return sim_plain.velocity;
}

// The first change to the player: from here the two are moved apart.
static void Move_Fork(void)
{
	if (sim_forked)
		return;

	setorigin(sim_modded, sim_plain.origin);
	sim_modded.velocity = sim_plain.velocity;
	sim_modded.flags = sim_plain.flags;
	sim_modded.pmove_flags = sim_plain.pmove_flags;
	sim_forked = TRUE;
}

// Something sets the player moving at this velocity before the command's movement.
void Move_SetVelocity(vector vel)
{
	if (!sim_running)
		return;

	Move_Fork();
	sim_modded.velocity = vel;
	sim_applied = TRUE;
}

/*
 * Something takes the player off the ground before the command's movement. On
 * its own that does not count as done to them: the view is not shifted until
 * their velocity has been changed as well.
 */
void Move_LeaveGround(void)
{
	if (!sim_running)
		return;

	Move_Fork();
	sim_modded.flags = sim_modded.flags - (sim_modded.flags & FL_ONGROUND);
}

/*
 * Keeps where the player is after a command once something has been done to
 * them, and forgets the command when a replay gets through it with nothing
 * done; one that could not move them from its base says nothing either way.
 * See check_org. The newest command can still change, so it is kept once it
 * has been sent.
 */
static void Move_Note(float frame)
{
	float slot = frame & PRED_MASK;

	if (frame >= clientcommandframe)
		return;

	if (sim_running && sim_forked)
	{
		check_org[slot] = sim_modded.origin;
		check_vel[slot] = sim_modded.velocity;
		check_frame[slot] = frame;
	}
	else if (!sim_stale)
	{
		check_frame[slot] = -1;
	}
}

// The player's movement over this command, which the input_* globals hold.
void Move_Step(float frame)
{
	if (sim_running)
	{
		runstandardplayerphysics(sim_plain);

		if (sim_forked)
			runstandardplayerphysics(sim_modded);
	}

	if (autocvar_cl_predict_debug)
		Move_Note(frame);
}

/*
 * The newest command is about to be replayed, and the input_* globals hold it.
 * Keeps how long it runs for; see move_cmd_frame.
 */
void Move_NewestBegin(void)
{
	move_cmd_have = TRUE;
	move_cmd_len = input_timelength;
}

/*
 * How far the view has got from the command before the newest to the newest.
 * FTE's newest command is the one still being put together, which grows with
 * the view, so there it is always all the way.
 */
float Move_ViewFraction(void)
{
	if (!engine_is_ezquake || !move_cmd_have || move_cmd_len <= 0)
		return 1;

	return bound(0, (cltime - move_cmd_time) / move_cmd_len, 1);
}

// What has been done to the player has come to this so far in this replay.
static vector Move_Shift(void)
{
	if (sim_running && sim_applied)
		return sim_modded.origin - sim_plain.origin;

	return '0 0 0';
}

/*
 * The view is moved by what has been done to the player. A player who was to be
 * moved, from a base that was not the one for this replay, has not been moved at
 * all; the view goes on to where it was going instead, as a shift dropped for a
 * frame and put back on the next would jerk the view away and back.
 */
void Move_ReplayEnd(void)
{
	float frac = Move_ViewFraction();

	if (engine_is_ezquake)
	{
		if (shift_cmd_frame != move_cmd_frame)
		{
			shift_cmd_frame = move_cmd_frame;
			shift_from = shift_shown;

			if (!sim_stale)
				shift_to = Move_Shift();
		}

		move_view_shift = shift_from + (shift_to - shift_from) * frac;
	}
	else if (sim_stale)
	{
		move_view_shift = shift_shown;
	}
	else
	{
		move_view_shift = Move_Shift();
	}
}
