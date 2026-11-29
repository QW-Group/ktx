/*
 * The player's own grappling hook, predicted.
 *
 * The server sends the hook's state as the last command it ran left it. The
 * weapon replay runs every command after that through here as well, which
 * gives the hook as the server will have it once those commands arrive: thrown,
 * flying, anchored, let go. It is rebuilt from the server's state on every
 * frame, so there is no predicted hook to keep and none to hand over.
 *
 * An anchored hook moves the player: before each command the server points the
 * player's velocity at the hook. The engine's own prediction knows nothing of
 * that, so while a hook is out the player's movement is replayed here twice
 * over the same commands, once with the pull and once without. The engine has
 * the second of those already; the view is shifted by the difference between
 * the two, which is nothing at all until the hook pulls.
 *
 * Only the world stops a predicted hook. One that the server lands on a
 * player, a door or a platform is put right when the server says so.
 */

// keep these in step with the server's grapple.c
const float HOOK_PULL_SPEED		= 800;
const float HOOK_FIRE_RATE		= 0.192;	// the smooth hook's wait before the next throw
const float HOOK_ATTACK_TIME	= 0.1;
const float HOOK_RAMP_STEPS		= 6;		// the smooth hook reaches its speed over this many commands
const float HOOK_FAST_SPEED		= 750;		// the view model leans in from this speed

/*
 * The server counts its own frames before a hook in flight may be called back.
 * A client cannot see those, so it counts time since the throw at the rate
 * servers run.
 */
const float HOOK_SERVER_FPS		= 77;

// a player's speed limit, which the smooth hook's pull starts from at the least
const float HOOK_MAXSPEED		= 320;

typedef struct
{
	float	flags;			// HOOKINFO_*
	float	style;			// k_ctf_hookstyle
	float	reset_time;		// weapon clock; no throw before this
	vector	org;			// the hook
	vector	vel;
	vector	throw_org;		// where it left from
	float	throw_time;		// ... and when, on the weapon clock
	vector	p_org;			// the player
	vector	p_vel;
	float	pullspeed;
	float	pullaccel;
} hstate_t;

static hstate_t	hs_server;	// the last state the server sent
static hstate_t	hs;			// scratch, rebuilt from hs_server every view frame
static float	hs_have;	// a state has arrived

static entity	sim_pull;	// the player as the hook moves them
static entity	sim_plain;	// the player as the engine predicts them
static float	sim_active;	// both are being moved this replay
static float	hook_pulled;	// the pull has been applied this replay

static entity	hook_model;	// the predicted hook, as drawn

/*
 * The replay moves in whole commands, and the view does not: ezQuake draws the
 * player on their way from where the command before the newest left them to
 * where the newest does. A hook, a chain and a pull that jumped a command at a
 * time would shake against that view, so they are drawn on the same way between
 * the same two.
 */
static float	hook_cmd_frame;		// the newest command, and when it was first seen
static float	hook_cmd_time;
static float	hook_cmd_len;		// how long it runs for
static float	prev_have;			// as the command before it left things:
static float	prev_out;
static vector	prev_org;			// the hook
static vector	hook_draw_org;		// the hook, as drawn

/*
 * What the pull comes to is kept from the first view of each command, and the
 * view moves to it from wherever it had got to. ezQuake predicts the player
 * once per command, from the server's state as it was then, and draws them
 * between that and the one before. The pull has to be the one that goes with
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
 * The view model's part in it. The server animates the hook in the player's
 * own think, which comes round once a command: the command that throws shows
 * the throw, and the first one to find the hook gone shows it coming back, each
 * for that command alone.
 */
static float	anim_thrown;		// on the command being replayed
static float	anim_released;
static float	anim_release_next;	// it went between commands: the next one shows it
static float	hook_in_flight;		// the hook's own flight is being replayed

// One-shot effects, as in the weapon replay: see frame_may_sound there.
static float	hook_frame;
static float	hook_may_sound;
static float	hook_last_sound_frame;

void Hook_Init(void)
{
	precache_sound("weapons/bounce2.wav");
	precache_sound("player/axhit2.wav");

	sim_pull = spawn();
	sim_plain = spawn();
	hook_model = spawn();

	hs_have = FALSE;
	hook_last_sound_frame = 0;
}

static vector Hook_ReadVector(void)
{
	vector v;

	v_x = readcoord();
	v_y = readcoord();
	v_z = readcoord();
	return v;
}

void Hook_Parse(float isnew)
{
	hs_server.flags = readbyte();
	hs_server.style = readbyte();
	hs_server.reset_time = readfloat();

	if (hs_server.flags & HOOKINFO_OUT)
	{
		hs_server.throw_org = Hook_ReadVector();
		hs_server.throw_time = readfloat();
		hs_server.vel = Hook_ReadVector();
		hs_server.org = Hook_ReadVector();
		hs_server.p_org = Hook_ReadVector();
		hs_server.p_vel = Hook_ReadVector();
	}

	if (hs_server.flags & HOOKINFO_ON)
	{
		hs_server.pullspeed = readfloat();
		hs_server.pullaccel = readfloat();
	}

	hook_custom_models = (hs_server.flags & HOOKINFO_CUSTOM) ? TRUE : FALSE;
	hs_have = TRUE;
}

/*
 * Whether the hook is ours to predict. The haste rune scales its speeds by a
 * server cvar, and a style this program was not written for could do anything,
 * so in both cases the server's hook is shown as it arrives.
 */
float Hook_Predictable(void)
{
	if (!autocvar_cl_predict_hook || !hs_have)
		return FALSE;

	if (hs_server.flags & HOOKINFO_NOPREDICT)
		return FALSE;

	return hs_server.style >= 1 && hs_server.style <= 4;
}

static float Hook_ThrowSpeed(void)
{
	if (hs.style == 3)
		return 800;
	if (hs.style == 4)
		return 1200;

	return 1050;
}

/*
 * How many server frames a hook has to have flown before letting go of the
 * trigger calls it back, or -1 when it never does. The classic hook flies
 * until it lands.
 */
static float Hook_CancelAfter(void)
{
	if (hs.style == 1)
		return 19;
	if (hs.style == 2)
		return 6;
	if (hs.style == 4)
		return 0;

	return -1;
}

/*
 * Something has happened to the hook on the frame being replayed. Returns
 * whether this is the time to make its sound; the replay comes past the same
 * frame again on every view frame until the server has seen it.
 */
static float Hook_Event(string what)
{
	if (!hook_may_sound)
		return FALSE;

	hook_last_sound_frame = max(hook_last_sound_frame, hook_frame);

	if (autocvar_cl_predict_debug)
		print(sprintf("hook: %s on frame %g\n", what, hook_frame));

	return TRUE;
}

// The frame about to be replayed, and whether its sounds are due.
void Hook_SetFrame(float f, float may_sound)
{
	anim_thrown = FALSE;
	anim_released = anim_release_next;
	anim_release_next = FALSE;

	hook_frame = f;
	hook_may_sound = (may_sound && (f > hook_last_sound_frame));
}

// Every view frame, whether or not anything is replayed in it.
void Hook_FrameBegin(void)
{
	shift_shown = hook_view_shift;

	if (clientcommandframe != hook_cmd_frame)
	{
		hook_cmd_frame = clientcommandframe;
		hook_cmd_time = cltime;
	}

	hook_predicting = FALSE;
	hook_view_shift = '0 0 0';
}

static void Hook_SimStart(entity e)
{
	setsize(e, '-16 -16 -24', '16 16 32');
	setorigin(e, hs.p_org);
	e.velocity = hs.p_vel;
	e.flags = (hs.flags & HOOKINFO_ONGROUND) ? FL_ONGROUND : 0;
	e.pmove_flags = 0;
	e.movetype = MOVETYPE_WALK;
	e.solid = SOLID_NOT;
	// the physics leaves out of its way the player whose number this is
	e.entnum = player_localentnum;
}

void Hook_ReplayBegin(void)
{
	hs = hs_server;
	sim_active = FALSE;
	hook_pulled = FALSE;
	prev_have = FALSE;
	anim_thrown = FALSE;
	anim_released = FALSE;
	anim_release_next = FALSE;
	hook_in_flight = FALSE;

	if (!Hook_Predictable() || !player_playable)
	{
		hs.flags = hs.flags - (hs.flags & (HOOKINFO_OUT | HOOKINFO_ON));
		return;
	}

	/*
	 * Where the player is comes with a hook that is out. A hook thrown in the
	 * commands being replayed has not been sent yet, so it flies and anchors
	 * here but pulls nobody until the server has seen the throw.
	 */
	if (hs.flags & HOOKINFO_OUT)
	{
		Hook_SimStart(sim_pull);
		Hook_SimStart(sim_plain);
		sim_active = TRUE;
	}
}

/*
 * The hook comes back. Returns what the server sets the weapon's
 * attack_finished to when it does.
 */
static float Hook_Release(float now)
{
	hs.flags = hs.flags - (hs.flags & (HOOKINFO_OUT | HOOKINFO_ON | HOOKINFO_HIDDEN));

	if (hook_in_flight)
		anim_release_next = TRUE;
	else
		anim_released = TRUE;

	if (Hook_Event("released"))
		Sound_PlayPredicted("weapons/bounce2.wav", CHAN_WEAPON);

	if (hs.style == 1)
	{
		hs.reset_time = now + HOOK_FIRE_RATE;
		return now + HOOK_FIRE_RATE / 2;
	}

	hs.reset_time = now;
	return now;
}

// The smooth hook's pull, one command on: towards full speed from either side.
static void Hook_RampPull(void)
{
	float step = hs.pullaccel;

	if (step > 0)
		hs.pullspeed = (hs.pullspeed < HOOK_PULL_SPEED - step) ? hs.pullspeed + step : HOOK_PULL_SPEED;
	else if (step < 0)
		hs.pullspeed = (hs.pullspeed > HOOK_PULL_SPEED - step) ? hs.pullspeed + step : HOOK_PULL_SPEED;
}

/*
 * What the server does about the hook before it moves the player for a
 * command, and that movement. The input_* globals hold the command.
 *
 * Returns the weapon's new attack_finished when the hook comes back, and -1
 * otherwise.
 */
float Hook_PreMove(float weapon_is_hook, float now)
{
	float finished = -1;
	vector org, vel;
	float onground;

	if (hs.flags & HOOKINFO_ON)
	{
		if (weapon_is_hook && !(input_buttons & BUTTON_ATTACK))
		{
			finished = Hook_Release(now);
		}
		else if (sim_active)
		{
			if (hs.style == 1)
				Hook_RampPull();
			else
				hs.pullspeed = HOOK_PULL_SPEED;

			sim_pull.velocity = normalize(hs.org - sim_pull.origin) * hs.pullspeed;
			hook_pulled = TRUE;
		}
	}

	if (sim_active)
	{
		// ezQuake leaves the result in these as well, and others read them
		org = pmove_org;
		vel = pmove_vel;
		onground = pmove_onground;

		runstandardplayerphysics(sim_pull);
		runstandardplayerphysics(sim_plain);

		pmove_org = org;
		pmove_vel = vel;
		pmove_onground = onground;
	}

	return finished;
}

// How fast the player is going, as far as the hook can tell.
static float Hook_PlayerSpeed(void)
{
	if (sim_active)
		return vlen(sim_pull.velocity);

	return vlen(pmove_vel);
}

/*
 * Where the hook has flown to by now, on the weapon clock, and what it has hit.
 *
 * The whole flight is worked out from the throw each time. The server's hook
 * moves on the server's frames, so where it is when a state is sent depends on
 * which side of a frame that falls; flown on from there it would be drawn a
 * frame's flight forward and back on alternate states. From the throw it is one
 * steady path, a frame at most out of step with the server's.
 *
 * Returns the weapon's new attack_finished when the hook comes back, and -1
 * otherwise.
 */
static float Hook_Fly(float now, float weapon_is_hook)
{
	float after, flown;

	if (!(hs.flags & HOOKINFO_OUT) || (hs.flags & (HOOKINFO_ON | HOOKINFO_HIDDEN)))
		return -1;

	flown = max(0, now - hs.throw_time);
	after = Hook_CancelAfter();

	if (after >= 0 && flown * HOOK_SERVER_FPS > after
		&& weapon_is_hook && !(input_buttons & BUTTON_ATTACK))
	{
		return Hook_Release(now);
	}

	// The server moves a new missile one step at once; see NEWMIS_STEP.
	// viewweapon restricts the trace to the world; see Beam_Draw.
	traceline(hs.throw_org, hs.throw_org + hs.vel * (NEWMIS_STEP + flown),
	          MOVE_NOMONSTERS, viewweapon);
	hs.org = trace_endpos;

	if (trace_fraction == 1 && !trace_startsolid)
		return -1;

	hs.vel = '0 0 0';

	if (Hook_Event("anchored"))
		Sound_PlayPredictedAt("player/axhit2.wav", CHAN_WEAPON, hs.org);

	// It only holds while the trigger is down, whatever the weapon in hand.
	if (!(input_buttons & BUTTON_ATTACK))
		return Hook_Release(now);

	hs.flags |= HOOKINFO_ON;
	hs.pullspeed = max(Hook_PlayerSpeed(), HOOK_MAXSPEED);
	hs.pullaccel = (HOOK_PULL_SPEED - hs.pullspeed) / HOOK_RAMP_STEPS;

	if (sim_active)
		sim_pull.flags = sim_pull.flags - (sim_pull.flags & FL_ONGROUND);

	return -1;
}

// What the server's own frames have done with the hook by the end of a command.
float Hook_PostMove(float weapon_is_hook, float now)
{
	float finished;

	hook_in_flight = TRUE;
	finished = Hook_Fly(now, weapon_is_hook);
	hook_in_flight = FALSE;

	return finished;
}

/*
 * The trigger is down with the hook in hand and the weapon ready. Throws the
 * hook unless it is out already or still cooling down.
 *
 * Returns as the two above do. The caller sets attack_finished for the attack
 * itself first.
 */
float Hook_Attack(float now)
{
	vector org;

	if ((hs.flags & HOOKINFO_OUT) || hs.reset_time > now)
		return -1;

	org = sim_active ? sim_pull.origin : Pred_OriginForFrame(hook_frame);

	makevectors(input_angles);

	org += v_forward * 16;
	org_z += 16;
	hs.org = org;
	hs.throw_org = org;
	hs.throw_time = now;
	hs.vel = v_forward * Hook_ThrowSpeed();
	hs.flags |= HOOKINFO_OUT;
	anim_thrown = TRUE;

	if (Hook_Event("thrown"))
		Sound_PlayPredicted("weapons/ax1.wav", CHAN_WEAPON);

	return Hook_Fly(now, TRUE);
}

/*
 * The hook has been chosen while another weapon was in hand. The server calls
 * back a hook that is still out when that happens, which is how a player who
 * hangs from it with another weapon lets go.
 */
float Hook_Selected(float now)
{
	if (!(hs.flags & HOOKINFO_OUT))
		return -1;

	return Hook_Release(now);
}

// The view model's frame while the hook is in hand.
float Hook_ViewFrame(void)
{
	if (anim_thrown)
		return 2;
	if (anim_released)
		return 5;
	if (!(hs.flags & HOOKINFO_OUT))
		return 0;

	return (Hook_PlayerSpeed() >= HOOK_FAST_SPEED) ? 4 : 3;
}

// What the pull has come to so far in this replay.
static vector Hook_Shift(void)
{
	if (sim_active && hook_pulled)
		return sim_pull.origin - sim_plain.origin;

	return '0 0 0';
}

/*
 * The newest command is about to be replayed, and the input_* globals hold it.
 * Keeps how things stand before it; see hook_cmd_frame.
 */
void Hook_NewestBegin(void)
{
	prev_have = TRUE;
	prev_out = (hs.flags & HOOKINFO_OUT) ? TRUE : FALSE;
	prev_org = hs.org;
	hook_cmd_len = input_timelength;
}

/*
 * How far the view has got from the command before the newest to the newest.
 * FTE's newest command is the one still being put together, which grows with
 * the view, so there it is always all the way.
 */
static float Hook_ViewFraction(void)
{
	if (!engine_is_ezquake || !prev_have || hook_cmd_len <= 0)
		return 1;

	return bound(0, (cltime - hook_cmd_time) / hook_cmd_len, 1);
}

void Hook_ReplayEnd(void)
{
	float frac;

	if (!Hook_Predictable() || !player_playable)
		return;

	// from here the server's copy of our hook is not drawn; see Hook_Draw
	hook_predicting = TRUE;

	frac = Hook_ViewFraction();
	hook_draw_org = hs.org;

	if (frac < 1 && prev_out && (hs.flags & HOOKINFO_OUT))
		hook_draw_org = prev_org + (hs.org - prev_org) * frac;

	if (engine_is_ezquake)
	{
		if (shift_cmd_frame != hook_cmd_frame)
		{
			shift_cmd_frame = hook_cmd_frame;
			shift_from = shift_shown;
			shift_to = Hook_Shift();
		}

		hook_view_shift = shift_from + (shift_to - shift_from) * frac;
	}
	else
	{
		hook_view_shift = Hook_Shift();
	}

	if (autocvar_cl_predict_debug > 1 && (hs.flags & HOOKINFO_OUT))
	{
		print(sprintf("hook: %s at %s, pull moves the view %g\n",
		              (hs.flags & HOOKINFO_ON) ? "anchored" : "flying",
		              vtos(hs.org), vlen(hook_view_shift)));
	}
}

/*
 * Draw the hooks: every chain, and the predicted hook itself. The server's
 * hooks are projectiles and draw themselves.
 */
void Hook_Draw(void)
{
	vector from;

	Projectile_DrawChains();

	if (!hook_predicting || !(hs.flags & HOOKINFO_OUT))
		return;

	// The chain hangs from the player, who is where the view is.
	from = pmove_org + hook_view_shift;

	if (!(hs.flags & HOOKINFO_ON) || vlen(hook_draw_org - from) > HOOK_CHAIN_MIN)
		Projectile_DrawChain(from, hook_draw_org, hook_custom_models);

	// in a player, where the server does not show it either
	if (hs.flags & HOOKINFO_HIDDEN)
		return;

	if (hook_model.hook_custom != hook_custom_models + 1)
	{
		setmodel(hook_model, hook_custom_models ? "progs/star.mdl" : "progs/v_spike.mdl");
		hook_model.hook_custom = hook_custom_models + 1;
	}

	setorigin(hook_model, hook_draw_org);

	if (hs.vel != '0 0 0')
		hook_model.angles = HOOK_SPIN * time;

	addentity(hook_model);
}
