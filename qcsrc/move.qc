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
 * The replay moves in whole commands, and what is drawn need not: ezQuake can
 * draw the player on their way from where one command left them to where the
 * next does; see Move_EngineLerps. The newest command, when it was first seen
 * and how long it runs for say how far on that way a frame is.
 */
static float	move_cmd_frame;		// the newest command, and when it was first seen
static float	move_cmd_time;
static float	move_cmd_len;		// how long it runs for
static float	move_cmd_have;		// it has been replayed this view frame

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
 * ezQuake builds whole commands at its physics rate, predicts the player
 * through the newest one once, and draws them between where the last three
 * commands left them, on a clock made of the commands' lengths that runs a
 * little behind the present; see CL_LerpMove in its cl_pred.c. The player is
 * drawn from the replay the same way. A view that started over on each command
 * would stand still for a frame each time.
 *
 * A player who rides a plat, a door or a train of ours is drawn between
 * commands on it. Each command left them where it was as that command was
 * first replayed, and it has gone on since; drawn between those places, they
 * would be behind it by as much as they are drawn behind the present. So what
 * each command left them standing on is kept with where it was then, and each
 * place is brought on by as far as it has gone since.
 */
const float		LERP_JUMP		= 100;	// a step further than this on any axis is not drawn across

static float	lerp_frame;		// the newest command the history was moved on for
static vector	lerp_org0;		// where the newest command left the player
static vector	lerp_org1;		// ... and the one before it
static vector	lerp_org2;
static float	lerp_time0;		// when each of those ends, on that clock
static float	lerp_time1;
static float	lerp_time2;
static entity	lerp_ride0;		// the plat, door or train of ours each left them standing on, or world,
static entity	lerp_ride1;
static entity	lerp_ride2;
static vector	lerp_rode0;		// ... and where that was then
static vector	lerp_rode1;
static vector	lerp_rode2;
static float	lerp_latency;	// how far behind the present the player is drawn
static float	lerp_now;		// the player is drawn this way on this frame
static float	lerp_prev;		// ... and was on the last frame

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
 * far from where the replay has them, and less far on each frame. As much of it
 * as a player with one server frame of latency would see is not held back, so
 * a hit is still felt as one.
 *
 * cl_predict_smoothview, as in ezQuake's antilag fork, whose numbers these
 * are: 0 draws the player where the replay has them, and from 0.1 to 2 a
 * difference is drawn off more slowly the higher it is.
 */
const float		SMOOTH_MIN		= 4;	// a difference no longer than this is left as it is
const float		SMOOTH_MAX		= 64;	// one this long is a teleport or the like; no more is held

static float	smooth_frame;	// the command kept, or -1
static vector	smooth_org;		// where the replay left the player after it
static entity	smooth_ride;	// the plat, door or train of ours they stood on then, or world,
static vector	smooth_rode;	// ... and where that was; see lerp_ride0
static float	smooth_span;	// how long the commands replayed so far run for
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
	base_org = Read_Coords();
	base_vel = Read_Coords();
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
	lerp_prev = lerp_now;
	lerp_now = FALSE;

	if (clientcommandframe != move_cmd_frame)
	{
		move_cmd_frame = clientcommandframe;
		move_cmd_time = cltime;
	}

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

		if (len >= SMOOTH_MAX)
		{
			smooth_off = '0 0 0';
		}
		else if (len > SMOOTH_MIN && smooth_span > SERVER_FRAME && autocvar_cl_predict_smoothview >= 0.1)
		{
			smooth_off += d * (1 - SERVER_FRAME / smooth_span);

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
 * still to be drawn off, which is brought down the faster the more of it there
 * is, and no further off than the world and our plats, doors and trains let
 * them be. One who was not drawn where a replay had them on the last frame has
 * nothing to be drawn off from.
 */
static vector Move_Smoothed(vector org)
{
	float left = min(vlen(smooth_off), SMOOTH_MAX);
	float dt = bound(0, cltime - smooth_time, SERVER_FRAME_MAX);
	float rate = 1400;

	smooth_time = cltime;

	if (left < 8)
		rate = 200;
	else if (left < 16)
		rate = 500;
	else if (left < 32)
		rate = 800;

	left -= rate * bound(0.1, 2 - autocvar_cl_predict_smoothview, 2) * dt;

	if (left <= 0 || !own_prev || autocvar_cl_predict_smoothview < 0.1)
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
	move_cmd_have = FALSE;
	smooth_span = 0;

	if (!player_playable)
		return;

	if (!base_have || base_frame != frame)
	{
		sim_stale = TRUE;
		return;
	}

	if (base_flags & MOVEINFO_NOWALK)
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
 * player with, and one that is heard leaves them with none; see CheckLand. It
 * holds what their feet are in against what that command left them in; see
 * WaterMove.
 */
static void Move_Footing(float frame, float jumped)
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
	}

	sim_last_vz = landed ? 0 : sim.velocity_z;
	sim_wet = wet;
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
		float guarded;

		sim_clock += input_timelength;
		guarded = sim_clock - sim_spawn < RESPAWN_GUARD;

		// a jump the server discards: the 270 it adds leaves them with no speed upwards
		if (guarded && (input_buttons & BUTTON_JUMP))
			sim.velocity_z = -270;

		if (sim_movers)
		{
			sim_time += input_timelength;
			Mover_ReplayTo(sim_time, sim);
		}

		runstandardplayerphysics(sim);

		if (frame < clientcommandframe && !(base_flags & MOVEINFO_NOTELEPORT))
			sim_teleported = Teleport_Take(sim);

		// nothing is drawn off across a teleporter
		if (sim_teleported)
		{
			sim_applied = TRUE;
			smooth_off = '0 0 0';
		}

		// a jump the server discards makes no sound there either
		if (frame < clientcommandframe)
			Move_Footing(frame, !guarded && !held && (sim.pmove_flags & PMF_JUMP_HELD));

		smooth_span += input_timelength;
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
 * The newest command is about to be replayed, and the input_* globals hold it.
 * Keeps how long it runs for; see move_cmd_frame.
 */
void Move_NewestBegin(void)
{
	move_cmd_have = TRUE;
	move_cmd_len = input_timelength;
}

// Whether ezQuake draws its player between commands, as Move_Between does.
static float Move_EngineLerps(void)
{
	if (!engine_is_ezquake)
		return FALSE;

	return cvar("cl_independentPhysics") && !cvar("cl_nolerp");
}

/*
 * How far a frame has got from the command before the newest to the newest,
 * for what is drawn on its way between the two where the player is; see
 * Move_Between. Elsewhere it is always all the way: FTE's newest command is the
 * one still being put together, which grows with the view.
 */
float Move_ViewFraction(void)
{
	if (!Move_EngineLerps() || !move_cmd_have || move_cmd_len <= 0)
		return 1;

	return bound(0, (cltime - move_cmd_time) / move_cmd_len, 1);
}

/*
 * Where ezQuake would draw the player, as it draws its own: between where the
 * last three commands left them, on its clock; see lerp_frame. target is where
 * the replay has them after the newest command, when have says it could move
 * them; otherwise there is only the history to go on.
 */
static vector Move_Between(float have, vector target)
{
	float newcmd = (move_cmd_frame != lerp_frame);
	float len = SERVER_FRAME;
	float steps, simtime, tfrom, tto;
	vector from, to, d;
	entity ride = own_ride;

	if (move_cmd_have && move_cmd_len > 0)
		len = move_cmd_len;

	if (!lerp_prev)
	{
		// not drawn this way on the last frame, so the history starts over
		if (!have)
			return pmove_org + own_shift_prev;

		lerp_org0 = target;
		lerp_org1 = target;
		lerp_org2 = target;
		lerp_time0 = cltime;
		lerp_time1 = lerp_time0 - len;
		lerp_time2 = lerp_time1 - len;
		lerp_ride0 = ride;
		lerp_ride1 = ride;
		lerp_ride2 = ride;
		lerp_rode0 = ride.origin;
		lerp_rode1 = ride.origin;
		lerp_rode2 = ride.origin;
		lerp_latency = len;
		lerp_frame = move_cmd_frame;
		newcmd = FALSE;
	}
	else if (newcmd)
	{
		// A command the player could not be moved over is taken to have gone
		// as the one before it did, on what they stood on then.
		if (!have)
		{
			ride = lerp_ride0;
			from = Move_Carried(lerp_org0, lerp_ride0, lerp_rode0);
			target = from + (from - Move_Carried(lerp_org1, lerp_ride1, lerp_rode1));
		}

		/*
		 * The clock moves on by every command since the last frame, as the
		 * engine's does when it draws more slowly than it builds them. Only
		 * the newest one's length is known here, and they are much alike.
		 */
		steps = bound(1, move_cmd_frame - lerp_frame, PRED_BACKUP);

		lerp_org2 = lerp_org1;
		lerp_org1 = lerp_org0;
		lerp_org0 = target;
		lerp_time2 = lerp_time1;
		lerp_time1 = lerp_time0;
		lerp_time0 = lerp_time0 + len * steps;
		lerp_ride2 = lerp_ride1;
		lerp_ride1 = lerp_ride0;
		lerp_ride0 = ride;
		lerp_rode2 = lerp_rode1;
		lerp_rode1 = lerp_rode0;
		lerp_rode0 = ride.origin;
		lerp_frame = move_cmd_frame;
	}

	lerp_now = TRUE;

	/*
	 * The engine keeps how far behind the present it draws between the oldest
	 * and the newest command it holds, and takes a little off it with each new
	 * one, so the view creeps towards the present. Where the player is drawn
	 * goes by the clock as it stood before it was put right, as there.
	 */
	simtime = cltime - lerp_latency;

	if (simtime > lerp_time0)
		lerp_latency = cltime - lerp_time0;
	else if (simtime < lerp_time2)
		lerp_latency = cltime - lerp_time2;
	else if (newcmd)
		lerp_latency = lerp_latency - min(len * 0.005, 0.001);

	if (simtime > lerp_time1)
	{
		from = Move_Carried(lerp_org1, lerp_ride1, lerp_rode1);
		to = Move_Carried(lerp_org0, lerp_ride0, lerp_rode0);
		tfrom = lerp_time1;
		tto = lerp_time0;
	}
	else
	{
		from = Move_Carried(lerp_org2, lerp_ride2, lerp_rode2);
		to = Move_Carried(lerp_org1, lerp_ride1, lerp_rode1);
		tfrom = lerp_time2;
		tto = lerp_time1;
	}

	// a teleport, or the like, is not drawn on the way
	d = to - from;

	if (fabs(d_x) > LERP_JUMP || fabs(d_y) > LERP_JUMP || fabs(d_z) > LERP_JUMP)
		return Move_Carried(lerp_org0, lerp_ride0, lerp_rode0);

	if (tto <= tfrom)
		return to;

	return from + d * bound(0, (simtime - tfrom) / (tto - tfrom), 1);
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

	if (Move_EngineLerps())
		org = Move_Between(sim_running, org);

	own_org = org;
	own_now = TRUE;
	own_stale = !sim_running;
	move_view_shift = org - pmove_org;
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
		if (!getinputstate(f))
			break;

		Move_Step(f);
	}

	if (getinputstate(clientcommandframe))
	{
		Move_NewestBegin();
		Move_Step(clientcommandframe);
	}

	Move_ReplayEnd();
}

/*
 * For cl_predict_debug, on every frame the player is drawn where the replay has
 * them: how far that is from the engine's player, told of once a second. With
 * nothing done to the player the figure should be near nothing in ezQuake. FTE
 * draws its own player about a network frame in the past and the replay runs
 * to the present, so there it comes to a few units while they run.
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
