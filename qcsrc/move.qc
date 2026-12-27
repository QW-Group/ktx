/*
 * The player's own movement, replayed.
 *
 * The engine predicts the player from the commands the server has not seen
 * yet, and knows nothing of what the server does to them between those
 * commands, such as a grappling hook's pull. So the player's movement is
 * replayed here over the same commands, from where the server had them after
 * the last command it ran: with the engine's own player physics, and with
 * what is done to them on the way. They are drawn where that leaves them. The
 * engine works the view out from there, with its own view height, bob and
 * kick, and move_view_shift says how far that is from where the engine has
 * them, for what is drawn from the player.
 *
 * It is done for a player in play, whether or not the weapon is predicted. One
 * who is not in play is left to the engine: the physics would walk a corpse.
 * So is one the server does not move as it does a walking player, such as a
 * racer held at the start: the engine is told how they move, and the replay is
 * not. And so is every player where the server does not run its antilag, as it
 * sends nothing to move them from; see Pred_Antilag.
 *
 * Where the server's word on the player differs from what the replay had made
 * of them, the difference is drawn off over a few frames; see smooth_frame.
 * The player's jump, their landing and their feet going into water are heard
 * as the replay comes to them; see Move_Footing.
 *
 * The plats, doors and trains the server hands over to us are moved here, and
 * of all that moves the player only this replay knows of them; see mover.qc.
 *
 * A command that leaves the player in a teleporter puts them at its exit; see
 * teleport.qc.
 */

/*
 * Where the server had the player after the last command it ran, and which
 * command that was: the one servercommandframe named as it arrived.
 */
static float	base_have;			// one has arrived
static float	base_frame;
static float	base_flags;			// MOVEINFO_*
static float	base_time;			// the server time it was sent at
static float	base_moved;			// ... and that of the frame its movers were last moved in; see Move_ReplayBegin
static vector	base_org;
static vector	base_vel;
static float	base_ride;			// the number of the mover of ours they stood on, or 0,
static vector	base_rode;			// ... and where it was then
static float	base_kick_scale;	// what the server scales the player's knockback by
static float	base_teleports;		// how many teleporters have taken them; see teleport.qc
static float	base_waterjump;		// what is left of their jump out of water, in seconds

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

static entity	sim;			// the player, as the replay moves them
static float	sim_running;	// they are being moved in this replay
static float	sim_applied;	// something has been done to them in this replay; see check_org
static float	sim_teleported;	// the command just replayed left them in a teleporter
static float	sim_stale;		// they were to be moved, from a base this replay cannot use
static float	sim_last_vz;	// their speed upwards as the command before left it; see Move_Footing
static float	sim_movers;		// the movers go on with the commands of this replay; see Mover_ReplayTo
static float	sim_time;		// ... and the server time they have got to
static float	sim_wet;		// ... and whether it left their feet in water, slime or lava
static float	footing_frame;	// the newest command whose jump or landing has been heard

/*
 * For a moment after a spawn the server discards a jump: it takes from the
 * player the speed the jump is about to give them; see PlayerJump. It counts
 * that moment on the weapon clock, which the weapon's state brings: what the
 * clock stood at as a command ended, and as the player last spawned. The
 * replay takes the clock on from there over its commands, and holds the time
 * since the spawn against the moment as the weapon does; see WeaponState_Step.
 */
static float	clock_frame;	// the command the clock is known as of
static float	clock_time;		// what it stood at as that command ended
static float	clock_spawn;	// what it stood at as the player last spawned
static float	sim_clock;		// the clock as the command just replayed ended
static float	sim_spawn;		// clock_spawn, or long before where the clock is not known for the base

/*
 * Where the player is drawn, with what the engine works the view out from, and
 * whether they are drawn there on this frame. A frame that does not set
 * own_now leaves the engine's view as it is.
 */
static entity	view_ent;		// handed to V_CalcRefdef, never drawn
static float	own_now;		// the player is drawn where the replay has them on this frame
static float	own_prev;		// ... and was on the last frame
static vector	own_org;
static vector	own_vel;
static float	own_flags;
static entity	own_ride;		// the plat, door or train of ours they stand on, or world; see Mover_Ridden
static float	own_stale;		// the replay could not move them on this frame; see Move_ReplayEnd
static vector	own_shift_prev;	// how far from the engine's player they were drawn on the last frame

/*
 * The server's word on the player can put them where the replay did not have
 * them: another player's rocket has pushed them, or a rocket of their own went
 * off against a player and not where it was predicted to. Each replay starts
 * from what the server says, so all of the difference would show at once, and
 * it is as large as the player's latency is long.
 *
 * Where a replay leaves the player after the newest command that has been sent
 * is kept, and the next replay to get through that command is held against it.
 * What they differ by is drawn off over a few frames: the player is drawn that
 * far from where the replay has them, and half as far each SMOOTH_HALF.
 *
 * cl_predict_smoothview, as in ezQuake's antilag fork, whose numbers these
 * are: 0 draws the player where the replay has them, and from 0.1 a
 * difference is drawn off more slowly the higher it is.
 */
const float		SMOOTH_MIN		= 1;	// a difference no longer than this is left as it is
const float		SMOOTH_SNAP		= 160;	// one this long is a teleport or the like
const float		SMOOTH_MAX		= 96;	// no more than this is held
const float		SMOOTH_HALF		= 0.08;	// seconds

static float	smooth_frame;	// the command kept, or -1
static vector	smooth_org;		// where the replay left the player after it
static entity	smooth_ride;	// the plat, door or train of ours they stood on then, or world,
static vector	smooth_rode;	// ... and where that was; see Move_Carried
static vector	smooth_off;		// how far from where the replay has them the player is drawn
static float	smooth_time;	// when that was last brought down

/*
 * For cl_predict_debug, told of once a second: how far from where the engine
 * has the player they were drawn.
 */
static float	report_start;	// when the second being told of began
static float	report_frames;	// how many frames it has had
static float	report_max;		// the furthest the player was drawn from the engine's
static float	report_stale;	// the frames the replay could not move the player on

/*
 * For cl_predict_debug: where the replay last had the player after each
 * command, while something was done to them. Once the server has run the
 * command too, the difference from where it put them is how far the player
 * has to be put right.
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
	sim = spawn();
	view_ent = spawn();

	base_have = FALSE;
	smooth_frame = -1;

	for (float i = 0; i < PRED_BACKUP; i++)
		check_frame[i] = -1;
}

// The server has run a command on which the replay had done something to the player.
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
	base_teleports = readbyte();
	base_waterjump = readshort() / 1000;
	// Where they are, and the mover's place below, come as floats and not as
	// coords: see MovePrediction_SendEntity() in the server's client.c.
	base_org = Read_Floats();
	base_vel = Read_Floats();
	base_ride = 0;
	base_kick_scale = 1;

	if (base_flags & MOVEINFO_RIDE)
	{
		base_ride = readshort();
		base_rode = Read_Floats();
	}

	if (base_flags & MOVEINFO_SCALE)
		base_kick_scale = readfloat();

	base_splashes = (base_flags >> MOVEINFO_SPLASH_SHIFT) & MOVEINFO_SPLASH_MASK;

	for (float i = 0; i < base_splashes; i++)
	{
		base_splash_fired[i] = readfloat();
		base_splash_due[i] = readfloat();
		base_splash_org[i] = Read_Floats();
	}

	// The replay starts after the command this accounts for; see WeaponState_Parse.
	base_frame = servercommandframe;
	base_time = time;
	base_moved = 0;
	base_have = TRUE;

	Teleport_Base(base_teleports, base_org, isnew);

	if (autocvar_cl_predict_debug)
		Move_TakenOver();
}

// The weapon clock as this command ended on the server, and as the player
// last spawned; see clock_frame.
void Move_Clock(float frame, float clock, float spawn)
{
	clock_frame = frame;
	clock_time = clock;
	clock_spawn = spawn;
}

/*
 * The player is back in play, and what is held says where the server had
 * them before that. Nothing is replayed from it; the next to arrive is theirs.
 */
void Move_Discard(void)
{
	base_have = FALSE;
	smooth_frame = -1;
	smooth_off = '0 0 0';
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
	own_shift_prev = move_view_shift;
	own_prev = own_now;
	own_now = FALSE;
	move_view_shift = '0 0 0';
}

// Where a command left the player, brought on by as far as what they stood on has gone since.
static vector Move_Carried(vector org, entity ride, vector rode)
{
	if (ride.is_mover)
		return org + ride.origin - rode;

	return org;
}

// What the player's feet are in, asked where the server's physics asks it.
static float Move_Feet(void)
{
	return pointcontents(sim.origin + [0, 0, sim.mins_z + 1]);
}

/*
 * The replay has the player after this command. If it is the one that was
 * kept, what they differ by from where the last replay had them is set aside
 * to be drawn off. The newest command that has been sent is kept for the next
 * replay; see smooth_frame.
 */
static void Move_SmoothAt(float frame)
{
	vector d;
	float len;

	if (frame == smooth_frame)
	{
		smooth_frame = -1;
		d = Move_Carried(smooth_org, smooth_ride, smooth_rode) - sim.origin;
		len = vlen(d);

		if (len >= SMOOTH_SNAP)
		{
			smooth_off = '0 0 0';
		}
		else if (len > SMOOTH_MIN && autocvar_cl_predict_smoothview >= 0.1)
		{
			smooth_off += d;

			if (autocvar_cl_predict_debug)
			{
				print(sprintf("move: off by %g units after frame %g, %g of them to be drawn off\n",
				              len, frame, vlen(smooth_off)));
			}
		}
	}

	if (frame == clientcommandframe - 1)
	{
		smooth_frame = frame;
		smooth_org = sim.origin;
		smooth_ride = Mover_Ridden(sim, base_ride);
		smooth_rode = smooth_ride.origin;
	}
}

/*
 * Where the player is drawn for a replay that has them here: off it by what is
 * still to be drawn off, and no further off than the world and our plats, doors and trains let
 * them be. One who was not drawn where a replay had them on the last frame has
 * nothing to be drawn off from.
 */
static vector Move_Smoothed(vector org)
{
	float left = min(vlen(smooth_off), SMOOTH_MAX);
	float dt = bound(0, cltime - smooth_time, SERVER_FRAME_MAX);

	smooth_time = cltime;
	left *= pow(0.5, dt / bound(0.025, SMOOTH_HALF * autocvar_cl_predict_smoothview, 0.25));

	if (left <= SMOOTH_MIN || !own_prev || autocvar_cl_predict_smoothview < 0.1)
	{
		smooth_off = '0 0 0';
		return org;
	}

	tracebox(org, sim.mins, sim.maxs, org + normalize(smooth_off) * left, MOVE_NOMONSTERS, sim);
	smooth_off = trace_endpos - org;

	return trace_endpos;
}

/*
 * A replay of the commands after this one is about to start, and a player in
 * play is moved over them from the base. That has to be the state after the
 * very command the replay starts after, or the replay would run some commands
 * twice or leave some out; from any other the player is not moved, and they
 * are drawn as Move_ReplayEnd says.
 */
void Move_ReplayBegin(float frame)
{
	sim_running = FALSE;
	sim_movers = FALSE;
	sim_applied = FALSE;
	sim_teleported = FALSE;
	sim_stale = FALSE;

	if (!player_playable)
		return;

	if (!base_have || base_frame != frame)
	{
		sim_stale = TRUE;
		return;
	}

	if (base_flags & MOVEINFO_NOWALK)
		return;

	// one who wants to see where the server has them
	if (engine_is_ezquake && cvar("cl_nopred"))
		return;

	setsize(sim, '-16 -16 -24', '16 16 32');
	setorigin(sim, base_org);

	// A rider stays with theirs as it is drawn, so for them all stay there.
	if (!(base_flags & MOVEINFO_RIDE))
	{
		// A packet can go out between two of the server's frames, with the
		// movers still where the last one left them. That frame's time is the
		// one it gives. By the time it was sent at, one that pushes the player
		// would already be inside them, where the physics holds them fast.
		if (!base_moved)
			base_moved = servertime ? servertime : base_time;

		sim_movers = TRUE;
		sim_time = base_time;
		Mover_PutAt(base_moved);
		Mover_ReplayClear(sim);
	}

	// One the server has standing on a plat, a door or a train of ours is
	// carried on with it to where it is here, which is not quite where the
	// server had it.
	if (base_flags & MOVEINFO_ONGROUND)
		setorigin(sim, Mover_Seat(base_org, base_ride, base_rode, sim));

	sim.velocity = base_vel;
	sim.flags = (base_flags & MOVEINFO_ONGROUND) ? FL_ONGROUND : 0;
	sim.pmove_flags = (base_flags & MOVEINFO_JUMPHELD) ? PMF_JUMP_HELD : 0;
	sim.teleport_time = base_waterjump;		// see Move_Physics
	sim_clock = clock_time;
	sim_spawn = (clock_frame == frame) ? clock_spawn : clock_time - 1;
	// one who stands was not falling, whatever has pushed them down since
	sim_last_vz = (base_flags & MOVEINFO_ONGROUND) ? 0 : base_vel_z;
	sim_wet = Move_Feet() <= CONTENT_WATER;
	sim.movetype = MOVETYPE_WALK;
	sim.solid = SOLID_NOT;
	// the physics leaves out of its way the player whose number this is
	sim.entnum = player_localentnum;
	sim_running = TRUE;

	Teleport_ReplayBegin(base_teleports);
	Move_SmoothAt(frame);
}

// Whether the player is being moved in this replay.
float Move_Running(void)
{
	return sim_running;
}

// Where the player is and how fast they are going, as far as the replay has got.
vector Move_Origin(void)
{
	return sim.origin;
}

// Whether that is in water to the waist, the server's waterlevel above 1.
float Move_Submerged(void)
{
	return sim_running && pointcontents(sim.origin + '0 0 4') <= CONTENT_WATER;
}

vector Move_Velocity(void)
{
	return sim.velocity;
}

// Something sets the player moving at this velocity before the command's movement.
void Move_SetVelocity(vector vel)
{
	if (!sim_running)
		return;

	sim.velocity = vel;
	sim_applied = TRUE;
}

// Something takes the player off the ground before the command's movement.
void Move_LeaveGround(void)
{
	if (!sim_running)
		return;

	sim.flags = sim.flags - (sim.flags & FL_ONGROUND);
	sim_applied = TRUE;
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

	if (sim_running && sim_applied)
	{
		check_org[slot] = sim.origin;
		check_vel[slot] = sim.velocity;
		check_frame[slot] = frame;
	}
	else if (!sim_stale)
	{
		check_frame[slot] = -1;
	}
}

/*
 * A command the server will see as it is here has moved the player. A jump
 * from the ground, a landing from a fall and their feet going into water or
 * coming out of it are heard the first time a replay comes to the command; a
 * later replay may tell it otherwise, and what the server then plays is left
 * as it is. They are made in the order the server makes them, in which a later
 * one takes the channel from an earlier.
 *
 * The server holds a landing against the speed the command before left the
 * player with, and one that is heard leaves them with none, not even what a
 * jump pad they land on gives them; see CheckLand. It holds what their feet are
 * in against what that command left them in; see WaterMove.
 */
static void Move_Footing(float frame, float jumped, float pushed)
{
	float feet = Move_Feet();
	float wet = feet <= CONTENT_WATER;
	float landed = (sim_last_vz < LAND_SPEED) && (sim.flags & FL_ONGROUND);

	if (frame > footing_frame)
	{
		footing_frame = frame;

		if (jumped)
			MoveSound_Jump();

		if (wet != sim_wet)
			MoveSound_Water(feet);

		if (landed)
			MoveSound_Land(sim_last_vz, feet);

		if (pushed)
			MoveSound_Push();
	}

	if (landed)
		sim.velocity_z = 0;

	sim_last_vz = sim.velocity_z;
	sim_wet = wet;
}

/*
 * The engine's movement over this command. A jump out of water runs on over
 * several of them: until they fall or stand on something the player neither
 * steers nor slows down, and what is in their way takes none of their speed.
 * The engine knows of it only in the command it starts in, so the rest is seen
 * to here; see waterjumptime in its pmove.c.
 */
static void Move_Physics(void)
{
	vector vel = sim.velocity, keys = input_movevalues;
	float left = sim.teleport_time;
	float deep;

	if (vel_z < 0 || (sim.flags & FL_ONGROUND))
		left = 0;

	deep = (left > 0 && Move_Submerged());
	if (left > 0)
		input_movevalues = '0 0 0';

	runstandardplayerphysics(sim);
	input_movevalues = keys;

	if (left > 0)
	{
		sim.velocity_x = vel_x;
		sim.velocity_y = vel_y;
		if (deep)
			sim.velocity_z = vel_z;
		left -= input_timelength;
	}
	else if (sim.velocity_z == WATERJUMP_SPEED)
	{
		left = WATERJUMP_TIME - input_timelength;
	}

	sim.teleport_time = max(left, 0);
}

/*
 * The player's movement over this command, which the input_* globals hold. One
 * the server will see as it is here takes them through a teleporter it leaves
 * them in; the one still being put together may yet end somewhere else.
 */
void Move_Step(float frame)
{
	sim_teleported = FALSE;

	if (sim_running)
	{
		float held = sim.pmove_flags & PMF_JUMP_HELD;
		float guarded, pushed = FALSE;

		sim_clock += input_timelength;
		guarded = sim_clock - sim_spawn < RESPAWN_GUARD;

		// a jump the server discards: the 270 it adds leaves them with no speed upwards
		// and its engine takes the button for one held since before; see SV_RunCmd
		if (guarded && (input_buttons & BUTTON_JUMP))
		{
			sim.velocity_z = -270;
			sim.pmove_flags = sim.pmove_flags | PMF_JUMP_HELD;
		}

		if (sim_movers)
		{
			sim_time += input_timelength;
			Mover_ReplayTo(sim_time, sim);
		}

		Move_Physics();

		if (frame < clientcommandframe && !(base_flags & MOVEINFO_NOTELEPORT))
			sim_teleported = Teleport_Take(sim, frame);

		if (!sim_teleported && !(base_flags & MOVEINFO_NOTELEPORT))
			pushed = Push_Take(sim);

		if (pushed)
			sim_applied = TRUE;

		// nothing is drawn off across a teleporter
		if (sim_teleported)
		{
			sim_applied = TRUE;
			smooth_off = '0 0 0';
		}

		// a jump the server discards makes no sound there either
		if (frame < clientcommandframe)
			Move_Footing(frame, !guarded && !held && (sim.pmove_flags & PMF_JUMP_HELD), pushed);

		Move_SmoothAt(frame);
	}

	if (autocvar_cl_predict_debug)
		Move_Note(frame);
}

// Whether the command just replayed took the player through a teleporter.
float Move_Teleported(void)
{
	return sim_teleported;
}

/*
 * The end of a replay. The player is drawn where it has them. A replay that
 * could not move them from its base has them follow the engine's player from
 * where they were drawn on the last frame: left to the engine for a frame and
 * taken back on the next, they would jerk away and back. With nothing to go
 * on, and for one who is not in play, the engine's view is left as it is.
 */
void Move_ReplayEnd(void)
{
	vector org = pmove_org + own_shift_prev;

	if (sim_running)
	{
		org = Move_Smoothed(sim.origin);
		own_vel = sim.velocity;
		own_flags = sim.flags;
		own_ride = Mover_Ridden(sim, base_ride);

		// one who has come to stand on a mover is drawn on it, where it is drawn
		if (sim_movers)
		{
			vector rode = own_ride.origin;

			Mover_ReplayEnd();
			org = Move_Carried(org, own_ride, rode);
		}

		Teleport_ReplayEnd();
	}
	else if (!sim_stale || !own_prev)
	{
		return;
	}

	own_org = org;
	own_now = TRUE;
	own_stale = !sim_running;
	move_view_shift = org - pmove_org;
}

// On a plat, a door or a train of ours the player goes with it, on every frame.
float Move_Riding(void)
{
	return base_ride || own_ride;
}

/*
 * Where the replay has the player after the last whole command. Until there is
 * a new one, or news from the server, only the command still being put together
 * has to be replayed again, from here; see WeaponState_ReplayStands.
 */
static vector	kept_org;
static vector	kept_vel;
static float	kept_flags;
static float	kept_pmove_flags;
static float	kept_waterjump;
static float	kept_applied;
static float	kept_last_vz;
static float	kept_wet;
static float	kept_clock;
static float	kept_time;

void Move_Keep(void)
{
	if (!sim_running)
		return;

	kept_org = sim.origin;
	kept_vel = sim.velocity;
	kept_flags = sim.flags;
	kept_pmove_flags = sim.pmove_flags;
	kept_waterjump = sim.teleport_time;
	kept_applied = sim_applied;
	kept_last_vz = sim_last_vz;
	kept_wet = sim_wet;
	kept_clock = sim_clock;
	kept_time = sim_time;

	if (sim_movers)
		Mover_ReplayKeep();
}

void Move_Resume(void)
{
	if (!sim_running)
		return;

	setorigin(sim, kept_org);
	sim.velocity = kept_vel;
	sim.flags = kept_flags;
	sim.pmove_flags = kept_pmove_flags;
	sim.teleport_time = kept_waterjump;
	sim_applied = kept_applied;
	sim_last_vz = kept_last_vz;
	sim_wet = kept_wet;
	sim_clock = kept_clock;
	sim_time = kept_time;

	if (sim_movers)
		Mover_ReplayResume();
}

/*
 * The player's movement replayed on its own, where the weapon is not: over
 * every command the server has not run, and the one still being put together,
 * as the weapon's replay goes over them; see WeaponState_Replay.
 */
void Move_ReplayAlone(void)
{
	// A demo has no commands to replay and no player of ours to move, and
	// without the server's antilag the player is the engine's to move.
	if (isdemo() || !Pred_Antilag() || !base_have)
		return;

	// too far behind: the commands since are no longer held
	if (clientcommandframe - base_frame >= PRED_MASK)
		return;

	Move_ReplayBegin(base_frame);

	for (float f = base_frame + 1; f < clientcommandframe; f++)
	{
		if (!Pred_InputState(f))
			break;

		Move_Step(f);
	}

	if (clientcommandframe > base_frame && Pred_InputState(clientcommandframe))
		Move_Step(clientcommandframe);

	Move_ReplayEnd();
}

/*
 * For cl_predict_debug, on every frame the player is drawn where the replay has
 * them: how far that is from the engine's player, told of once a second. The
 * replay runs to the present, and the engine draws its own player a little in
 * the past: FTE about a network frame, and ezQuake between where its last
 * commands left them. So with nothing done to the player the figure comes to a
 * few units while they run.
 */
static void Move_Report(void)
{
	if (!report_frames || cltime < report_start)
	{
		report_start = cltime;
		report_max = 0;
		report_stale = 0;
	}

	report_frames++;
	report_max = max(report_max, vlen(move_view_shift));

	if (own_stale)
		report_stale++;

	if (cltime - report_start < 1)
		return;

	print(sprintf("move: drawn up to %g units from the engine's player over %g frames\n",
	              report_max, report_frames));

	if (report_stale)
	{
		print(sprintf("move: the replay could not move the player on %g frames, and they followed the engine's\n",
		              report_stale));
	}

	report_frames = 0;
}

/*
 * The view goes where the player is drawn, before anything is drawn: the
 * engine works it out from where the replay has them, as it would from its own
 * prediction.
 */
void Move_ApplyView(void)
{
	if (!own_now)
		return;

	view_ent.origin = own_org;
	view_ent.velocity = own_vel;
	view_ent.flags = own_flags & FL_ONGROUND;
	V_CalcRefdef(view_ent, 0);

	if (autocvar_cl_predict_debug)
		Move_Report();
}
