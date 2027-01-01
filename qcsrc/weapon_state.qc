/*
 * The weapon state machine: parse the server's snapshot, replay unacknowledged
 * input on top of it, present the result as a view model.
 */

typedef struct
{
	float	impulse;
	float	weapon_index;
	float	ammo[AMMO_COUNT];
	float	attack_finished;
	float	client_nextthink;
	float	client_thinkindex;
	float	client_time;
	float	frame;
	float	pose_time;		// client_time at which that frame came up; never sent
	float	pose_prev;		// ... and the frame it is blended from
	float	predflags;
	float	ping;
	float	next_index;		// the weapon that comes in hand once this one has run dry
	float	nails_spent;	// by shots replayed on top of the snapshot; never sent
	float	cells_spent;	// ... and by the bolts
} wstate_t;

wstate_t	ws_server;		// the last snapshot the server sent
static wstate_t	ws_predicted;	// scratch, rebuilt from ws_server every view frame

static float	ws_have_state;		// a snapshot has arrived
static float	ws_state_frame;		// input frame the snapshot already accounts for
static float	ws_stale;			// holding a snapshot from a previous life
static float	weapon_generation;	// respawn counter, -1 until the first snapshot
static float	respawn_clock;		// client_time at the last spawn; see RESPAWN_GUARD
static float	lg_twidth;			// lightning sound may retrigger from this client_time

/*
 * The pose each command left, as last worked out. The view model is drawn from
 * the weapon clock, and a snapshot that agrees with these leaves it alone.
 */
static float	pose_command[PRED_BACKUP];	// the command a slot holds, or -1
static float	pose_clock[PRED_BACKUP];	// client_time as it ended
static float	pose_weapon[PRED_BACKUP];
static float	pose_frame[PRED_BACKUP];
static float	pose_from[PRED_BACKUP];		// pose_prev
static float	pose_start[PRED_BACKUP];	// pose_time

// what the view model shows on this frame
static float	shown_weapon;
static float	shown_frame;
static float	shown_prev;
static float	shown_blend;	// how far it has got from shown_prev to shown_frame
static float	vw_resttime;

/*
 * Replay walks the same input frames again every time we draw, so a one-shot
 * effect records the newest frame it has already fired on, and each replayed
 * frame is told whether it is allowed to fire one.
 */
static float	replay_frame;
static float	frame_may_sound;
static float	frame_may_projectile;
static float	last_sound_frame;
static float	last_projectile_frame;
/*
 * A frame number alone does not tell one shot from the next. The server may
 * fire a shot a command or two later than was predicted here: sv_speedcheck
 * cuts a command short when packets arrive in a bunch, the weapon clock the
 * shot waits on then runs behind ours, and the replay finds the same shot on a
 * newer frame than the one it was played on. So the weapon clock of the last
 * shot heard, and of the last one drawn, is kept as well, and a shot within
 * SHOT_SAME_WINDOW of it is that shot again. A shot that has moved has moved by
 * less than a command, and no weapon fires twice in under 0.1 s.
 */
static float	last_sound_clock;
static float	last_projectile_clock;

/*
 * Whether the server lets the weapon be predicted, and whether the hook is one
 * of ours to predict, are as the server's last word has them for every command
 * of a replay. So they are asked once for all of them, not with each.
 */
static float	replay_allowed;
static float	replay_hook;

void WeaponState_Reset(void)
{
	ws_have_state = FALSE;
	ws_state_frame = 0;
	weapon_generation = -1;
	// long past: the weapon clock starts at 0
	respawn_clock = -1;
	lg_twidth = 0;
	last_sound_frame = 0;
	last_projectile_frame = 0;
	// the weapon clock starts at 0, and nothing has been played at that either
	last_sound_clock = -1;
	last_projectile_clock = -1;

	for (float i = 0; i < PRED_BACKUP; i++)
		pose_command[i] = -1;
	vw_resttime = 0;
}

// The lightning gun owns two pieces of state outside the snapshot: its sound
// cadence and the predicted bolt.
static void WeaponState_ResetLightning(void)
{
	lg_twidth = 0;
	Beam_Clear();
}

// A frame comes up at this point on the weapon clock.
static void WeaponState_Pose(float frame)
{
	if (ws_predicted.frame == frame)
		return;

	ws_predicted.frame = frame;
	ws_predicted.pose_time = ws_predicted.client_time;
}

/*
 * Show a state's frame. A negative one in the table means "cycle", counting up
 * to its magnitude and starting again at 1.
 */
static void WeaponState_SetFrame(float frame)
{
	float next = frame;

	if (frame < 0)
	{
		next = ws_predicted.frame + 1;

		if (next > -frame)
			next = 1;
	}

	WeaponState_Pose(next);
}

// Nothing is scheduled: the animation has run out.
static void WeaponState_Unschedule(void)
{
	ws_predicted.client_thinkindex = 0;
	ws_predicted.client_nextthink = 0;
}

/*
 * Stop predicting until a fresh snapshot arrives. Whatever we hold describes a
 * life that has ended, and animating from it would replay the previous life's
 * last shot.
 */
void WeaponState_Discard(void)
{
	ws_stale = TRUE;
	WeaponState_ResetLightning();
}

// ==========================================================================
// Parsing
// ==========================================================================

/*
 * The generation changes when the player respawns. Everything predicted before
 * that belongs to the previous life, and the server throws away attacks for a
 * moment after spawning, so we do the same. Called once the timing fields are
 * read: the guard runs off the clock in this snapshot, not the one it replaces.
 *
 * The server counts that moment from the weapon clock at the spawn. It sets
 * attack_finished to the same value, and nothing can move it while attacks are
 * being thrown away, so that is where the spawn time is read from. A snapshot
 * that only arrives after the player has fired carries a later attack_finished;
 * its own clock is the earlier of the two then, and the guard is over anyway.
 */
static void WeaponState_NoteGeneration(float generation)
{
	if (weapon_generation >= 0 && generation != weapon_generation)
	{
		Pred_ConfirmTurn();
		Move_ResetSmoothing();
		respawn_clock = min(ws_server.attack_finished, ws_server.client_time);
		WeaponState_ResetLightning();
	}

	weapon_generation = generation;
}

/*
 * The axe runs one of two interchangeable swing chains. The server reports both
 * as the same think index, so recover the second chain from the frame it is
 * showing.
 */
static void WeaponState_RecoverAxeChain(void)
{
	if (ws_server.weapon_index != WEAPON_AXE)
		return;

	if (ws_server.frame >= 5
		&& ws_server.client_thinkindex >= 2 && ws_server.client_thinkindex <= 4)
	{
		ws_server.client_thinkindex += 4;
	}
}

void WeaponState_Parse(float isnew)
{
	float enc, generation;

	// all of it, every time; see WeaponPrediction_SendEntity() on the server
	ws_server.impulse = readbyte();

	enc = readbyte();
	ws_server.weapon_index = enc & WEAPONINFO_WEAPON_MASK;
	generation = enc >> WEAPONINFO_GENERATION_SHIFT;

	ws_server.ammo[AMMO_SHELLS] = readbyte();
	ws_server.ammo[AMMO_NAILS] = readbyte();
	ws_server.ammo[AMMO_ROCKETS] = readbyte();
	ws_server.ammo[AMMO_CELLS] = readbyte();

	ws_server.attack_finished = readfloat();
	ws_server.client_nextthink = readfloat();

	enc = readbyte();
	ws_server.client_thinkindex = enc & WEAPONINFO_THINK_MASK;
	ws_server.next_index = enc >> WEAPONINFO_NEXT_SHIFT;

	ws_server.client_time = readfloat();
	ws_server.frame = readbyte();

	ws_server.predflags = readbyte();
	ws_server.ping = readbyte() / 1000;

	WeaponState_NoteGeneration(generation);
	WeaponState_RecoverAxeChain();

	/*
	 * Say once that prediction is live, as the first snapshot lands. Only a
	 * client the server has accepted as a predicting one is sent any.
	 */
	if (!ws_have_state)
		print("\nCSQC Antilag ready\n");

	/*
	 * Replay has to start from the input frame this snapshot already includes.
	 * Capture it now: by the time we draw, the global has moved on, and any
	 * frame the snapshot did not see would be skipped.
	 */
	ws_state_frame = servercommandframe;
	ws_have_state = TRUE;
	Pred_Acknowledged(ws_state_frame);
	ws_stale = FALSE;

	// the movement discards a jump by the same clock; see Move_Clock
	Move_Clock(ws_state_frame, ws_server.client_time, respawn_clock);

	if (isnew)
	{
		vw_resttime = 0;
	}
}

// ==========================================================================
// State machine
//
// A state is entered, sets the view frame and any effects, and schedules the
// next one. client_thinkindex names the state that is scheduled, not the one
// being shown.
// ==========================================================================

/*
 * How much the player holds of an ammo pool. Written out per pool because
 * version 6 bytecode cannot index an array inside a struct with a variable.
 */
static float WeaponState_Ammo(float pool)
{
	if (pool == AMMO_SHELLS)
		return ws_predicted.ammo[AMMO_SHELLS];
	if (pool == AMMO_NAILS)
		return ws_predicted.ammo[AMMO_NAILS];
	if (pool == AMMO_ROCKETS)
		return ws_predicted.ammo[AMMO_ROCKETS];
	if (pool == AMMO_CELLS)
		return ws_predicted.ammo[AMMO_CELLS];

	return ws_predicted.ammo[AMMO_NONE];
}

// What is left of it with the shots that are being replayed paid for. Only
// nails and cells can go twice in a round trip.
static float WeaponState_Left(float pool)
{
	float left = WeaponState_Ammo(pool);

	if (pool == AMMO_NAILS)
		left -= ws_predicted.nails_spent;
	if (pool == AMMO_CELLS)
		left -= ws_predicted.cells_spent;

	return left;
}

// Keep the dry check cheap on commands that neither fire nor switch.
static float current_ammo;

static void WeaponState_UpdateAmmo(void)
{
	float idx = ws_predicted.weapon_index;

	if (idx == WEAPON_GRENADE_LAUNCHER && (ws_predicted.predflags & PRDFL_NOGRENADES))
		current_ammo = 0;
	else if (idx == WEAPON_GRENADE_LAUNCHER || idx == WEAPON_ROCKET_LAUNCHER)
		current_ammo = ws_predicted.ammo[AMMO_ROCKETS];
	else if (idx == WEAPON_SHOTGUN || idx == WEAPON_SUPER_SHOTGUN)
		current_ammo = ws_predicted.ammo[AMMO_SHELLS];
	else if (idx == WEAPON_NAILGUN || idx == WEAPON_SUPER_NAILGUN)
		current_ammo = WeaponState_Left(AMMO_NAILS);
	else if (idx == WEAPON_LIGHTNING)
		current_ammo = WeaponState_Left(AMMO_CELLS);
	else
		current_ammo = 1;
}

// Whether the player could switch to this weapon: they have to be carrying it
// and hold enough of what it fires.
static float WeaponState_CanSelect(float idx)
{
	if (!(Player_Items() & weapons[idx].itemflag))
		return FALSE;

	return WeaponState_Left(weapons[idx].ammo) >= weapons[idx].ammo_min;
}

// The order impulse 10 goes through the weapons in, and 12 the other way.
static float	cycle_weapons[] =
{
	WEAPON_AXE, WEAPON_HOOK, WEAPON_SHOTGUN, WEAPON_SUPER_SHOTGUN, WEAPON_NAILGUN,
	WEAPON_SUPER_NAILGUN, WEAPON_GRENADE_LAUNCHER, WEAPON_ROCKET_LAUNCHER, WEAPON_LIGHTNING
};

// The first weapon that way round that could be switched to, or 0 with none.
static float WeaponState_Cycle(float step)
{
	float count = cycle_weapons.length;
	float at = 0, idx;

	for (float i = 1; i < count; i++)
	{
		if (cycle_weapons[i] == ws_predicted.weapon_index)
			at = i;
	}

	// none in hand, or one the cycle does not have
	if (cycle_weapons[at] != ws_predicted.weapon_index)
		return 0;

	// all the way round, as the server does, to the one in hand
	for (float i = 0; i < count; i++)
	{
		at += step;
		if (at >= count)
			at = 0;
		if (at < 0)
			at = count - 1;

		idx = cycle_weapons[at];

		if (WeaponState_CanSelect(idx))
			return idx;
	}

	return 0;
}

enum
{
	SWITCH_APPLIED,
	SWITCH_BLOCKED,		// mid-animation; the impulse stays queued
	SWITCH_UNRESOLVED	// cannot select it; drop the impulse
};

// The hook's reply to something that may have brought it back; see hook.qc.
static void WeaponState_HookFinished(float finished)
{
	if (finished >= 0)
		ws_predicted.attack_finished = finished;
}

static inline float WeaponState_HookInHand(void)
{
	return ws_predicted.weapon_index == WEAPON_HOOK;
}

/*
 * What they hold has run dry, and the server puts another weapon in the
 * player's hands. It has said which with the last snapshot, for what they held
 * then; if there is nothing left for that one either, it is left to its word.
 */
static void WeaponState_RunDry(void)
{
	float next = ws_predicted.next_index;

	if ((ws_predicted.predflags & PRDFL_AUTO_LG) && Move_Running() && !Move_Swimming())
	{
		if (WeaponState_CanSelect(WEAPON_LIGHTNING))
			next = WEAPON_LIGHTNING;
	}

	if (WeaponState_CanSelect(next))
	{
		ws_predicted.weapon_index = next;
		WeaponState_UpdateAmmo();
		WeaponState_Unschedule();
		WeaponState_Pose(0);
	}
}

static float WeaponState_Switch(float impulse)
{
	float idx;

	idx = Weapon_ForImpulse(impulse);

	// The server refuses to switch until the current animation finishes, and
	// remembers the impulse until then. The hook asked for by name does not wait.
	if (ws_predicted.client_time < ws_predicted.attack_finished
		&& impulse != IMPULSE_HOOK)
	{
		return SWITCH_BLOCKED;
	}

	if (impulse == IMPULSE_CYCLE)
	{
		idx = WeaponState_Cycle(1);
	}
	else if (impulse == IMPULSE_CYCLE_BACK)
	{
		idx = WeaponState_Cycle(-1);
	}
	// In CTF, choosing the axe with the axe in hand chooses the hook.
	else if (idx == WEAPON_AXE && ws_predicted.weapon_index == WEAPON_AXE)
	{
		if (WeaponState_CanSelect(WEAPON_HOOK))
			idx = WEAPON_HOOK;
	}
	else if (idx == WEAPON_HOOK && !WeaponState_HookInHand())
	{
		// Asking for the hook by name with another weapon in hand calls back
		// one that is out, before the server looks at whether it is carried.
		WeaponState_HookFinished(Hook_Selected(ws_predicted.client_time));
	}

	if (!idx)
		return SWITCH_UNRESOLVED;

	if (!WeaponState_CanSelect(idx))
		return SWITCH_UNRESOLVED;

	if (ws_predicted.weapon_index != idx
		&& ws_predicted.weapon_index == WEAPON_LIGHTNING
		&& frame_may_projectile)
		Beam_Clear();

	// The weapon in hand too: the server ends its animation when it is chosen again.
	ws_predicted.weapon_index = idx;
	WeaponState_UpdateAmmo();
	WeaponState_Unschedule();
	WeaponState_Pose(0);
	return SWITCH_APPLIED;
}

/*
 * The sounds a state makes on entry.
 *
 * The lightning gun ticks every 100 ms but its sounds repeat far more slowly,
 * so lg_twidth holds the next client_time either may be heard at.
 */
static void WeaponState_PlaySounds(float idx, float a)
{
	float flags = weapons[idx].anim[a].flags;
	float chan = (flags & ANIM_SOUNDAUTO) ? CHAN_AUTO : CHAN_WEAPON;

	if ((flags & ANIM_LTIME) && ws_predicted.client_time < lg_twidth)
		return;

	Sound_PlayPredictedWeapon(weapons[idx].anim[a].sound, chan, idx);

	if (flags & ANIM_SOUND2)
	{
		/*
		 * Lightning restarts its loop sound freely but only re-strikes on the
		 * same slow cadence as the beam.
		 */
		if ((flags & ANIM_LGBEAM) && !(flags & ANIM_LTIME))
		{
			if (ws_predicted.client_time >= lg_twidth)
			{
				Sound_PlayPredictedWeapon(weapons[idx].anim[a].sound2,
				                          CHAN_WEAPON, idx);
				lg_twidth = ws_predicted.client_time + LG_SOUND_WINDOW;
			}
		}
		else
		{
			Sound_PlayPredictedWeapon(weapons[idx].anim[a].sound2,
			                          CHAN_WEAPON, idx);
		}
	}

	if (flags & ANIM_LTIME)
		lg_twidth = ws_predicted.client_time + LG_SOUND_WINDOW;
}

/*
 * Whether the shot being replayed is the one last played at this weapon clock,
 * come round again on a later frame; what names which of its effects is asked
 * about, for cl_predict_debug.
 */
static float WeaponState_SameShot(float clock, string what)
{
	if (fabs(ws_predicted.client_time - clock) >= SHOT_SAME_WINDOW)
		return FALSE;

	if (autocvar_cl_predict_debug)
	{
		print(sprintf("wpred: shot at %g is on frame %g now, %s not repeated\n",
		              clock, replay_frame, what));
	}

	return TRUE;
}

// Effects fire on entering a state, but only on a frame we have not already
// played them for: replay walks the same frames again every time we draw.
static void WeaponState_PlayEffects(float idx, float a)
{
	float flags = weapons[idx].anim[a].flags;
	float drawn;

	if (frame_may_sound && (flags & ANIM_SOUND))
	{
		if (!WeaponState_SameShot(last_sound_clock, "sound"))
			WeaponState_PlaySounds(idx, a);

		last_sound_clock = ws_predicted.client_time;
		last_sound_frame = max(last_sound_frame, replay_frame);
	}

	if (frame_may_projectile && (flags & ANIM_PROJECTILE))
	{
		// One drawn for this shot already flies on, from where it was fired
		// then: the server's takes over from it as from any other.
		drawn = WeaponState_SameShot(last_projectile_clock, "projectile");

		if (!drawn)
		{
			drawn = Projectile_SpawnLocal(idx, a, replay_frame, ws_predicted.ping,
			                              ws_predicted.predflags, ws_predicted.client_time);
		}

		if (drawn)
		{
			last_projectile_clock = ws_predicted.client_time;
			last_projectile_frame = max(last_projectile_frame, replay_frame);
		}
	}

	// Every shot, drawn or not: the kick of its splash is found afresh each time.
	if (flags & ANIM_PROJECTILE)
	{
		Knock_Shot(idx, a, replay_frame, ws_predicted.client_time,
		           ws_predicted.predflags);
	}

	if (frame_may_projectile && (flags & ANIM_LGBEAM))
	{
		Beam_Predict();
		last_projectile_frame = max(last_projectile_frame, replay_frame);
	}
}

/*
 * The weapon whose shot a firing state produces, which is not always the one in
 * hand. The super nailgun spends two nails a shot; with a single nail left the
 * server fires that one as the nailgun would, with its sound, its spike and its
 * alternating muzzle offset.
 *
 * The snapshot's nail count does not include shots still being replayed, so
 * those are counted here. That assumes shots cost ammo, which they do not
 * before a match or in deathmatch 4; there the count is high enough for the
 * few replayed shots not to matter.
 */
static float WeaponState_FiredAs(float idx, float flags)
{
	float nails;

	// the last shell in a super shotgun goes as the shotgun's would
	if (idx == WEAPON_SUPER_SHOTGUN && ws_predicted.ammo[AMMO_SHELLS] == 1)
		return WEAPON_SHOTGUN;

	if (!(flags & ANIM_PROJECTILE))
		return idx;
	if (idx != WEAPON_NAILGUN && idx != WEAPON_SUPER_NAILGUN)
		return idx;

	nails = ws_predicted.ammo[AMMO_NAILS] - ws_predicted.nails_spent;

	if (idx == WEAPON_SUPER_NAILGUN && nails >= 2)
	{
		ws_predicted.nails_spent += 2;
		WeaponState_UpdateAmmo();
		return idx;
	}

	// the nailgun's shot, whichever of the two is in hand
	ws_predicted.nails_spent += 1;
	WeaponState_UpdateAmmo();
	return WEAPON_NAILGUN;
}

// Whether the weapon lets all of its cells go at once where the player is now.
// The server shows that; it is no shot.
static float WeaponState_Discharges(float idx)
{
	return idx == WEAPON_LIGHTNING && (ws_predicted.predflags & PRDFL_DISCHARGE)
		&& Move_Running() && Move_Swimming();
}

static void WeaponState_Enter(float a, float buttons)
{
	float idx = ws_predicted.weapon_index;
	float flags, frame, alt, len;

	if (a < 0 || a >= weapons[idx].anim_count)
	{
		WeaponState_Unschedule();
		return;
	}

	flags = weapons[idx].anim[a].flags;

	// The idle state ends the animation.
	if (a == 0 && (flags & ANIM_DEFAULT))
	{
		frame = weapons[idx].anim[a].frame;

		WeaponState_Unschedule();
		if (frame >= 0)
			WeaponState_Pose(frame);
		return;
	}

	/*
	 * A looping fire state re-checks the trigger when it comes round. Letting
	 * go, or queueing a weapon switch, drops out to the idle state.
	 */
	if ((flags & ANIM_ATTACK) && (flags & ANIM_BRANCH)
		&& (!(buttons & BUTTON_ATTACK) || ws_predicted.impulse))
	{
		/*
		 * Every state in the table leaves .alt at 0, so this asks whether this
		 * weapon has an idle state to fall back to. Lightning's state 0 is an
		 * attack entry rather than an idle one, so it stops in the idle frame.
		 */
		alt = weapons[idx].anim[a].alt;

		if (weapons[idx].anim[alt].flags & ANIM_DEFAULT)
		{
			WeaponState_Enter(alt, buttons);
		}
		else
		{
			WeaponState_Unschedule();
			WeaponState_Pose(0);
		}
		return;
	}

	if (flags & ANIM_BRANCH)
	{
		if (current_ammo < 1)
		{
			WeaponState_Unschedule();
			WeaponState_Pose(0);
			WeaponState_RunDry();
			ws_predicted.attack_finished = ws_predicted.client_time + LG_ATTACK_TIME;	// and the nailguns'
			return;
		}

		if (WeaponState_Discharges(idx))
		{
			WeaponState_Unschedule();
			WeaponState_Pose(0);
			return;
		}
	}

	WeaponState_PlayEffects(WeaponState_FiredAs(idx, flags), a);

	if (flags & ANIM_LGBEAM)
	{
		ws_predicted.cells_spent++;
		WeaponState_UpdateAmmo();
	}

	WeaponState_SetFrame(weapons[idx].anim[a].frame);

	if (flags & ANIM_ATTACK)
	{
		if (idx == WEAPON_LIGHTNING)
			ws_predicted.attack_finished = ws_predicted.client_time + LG_ATTACK_TIME;
		else
			ws_predicted.attack_finished = ws_predicted.client_time
				+ Weapon_AttackTime(idx, ws_predicted.predflags);
	}

	ws_predicted.client_thinkindex = weapons[idx].anim[a].next;
	len = weapons[idx].anim[a].len;

	if (len)
		ws_predicted.client_nextthink = ws_predicted.client_time + len;
	else
		ws_predicted.client_nextthink = 0;
}

// The server reproduces one scheduled transition per player frame, so we do the
// same: no catching up on several at once.
static void WeaponState_Think(float buttons)
{
	float a = ws_predicted.client_thinkindex;
	float idx = ws_predicted.weapon_index;
	float held;

	if (!ws_predicted.client_nextthink)
		return;
	if (ws_predicted.client_time < ws_predicted.client_nextthink)
		return;
	if (a < 0 || a >= weapons[idx].anim_count)
		return;

	// The transition happens at its scheduled time, not at the end of the frame
	// that crossed it, so timings stay on the server's 100ms grid.
	held = ws_predicted.client_time;
	ws_predicted.client_time = ws_predicted.client_nextthink;
	ws_predicted.client_nextthink = 0;
	WeaponState_Enter(a, buttons);
	ws_predicted.client_time = held;
}

// x modulo 4, for a whole number that is not negative.
static float WeaponState_Mod4(float x)
{
	return x - floor(x / 4) * 4;
}

/*
 * The axe alternates between two swing animations. The server picks one of its
 * four with a hash of the fire time rather than a random number, so we can
 * reach the same answer; W_AxeSwing() in the server's weapons.c is the other
 * copy. Its odd picks are the second chain here.
 *
 * The server does this with integers: the time in milliseconds, plus itself
 * shifted right by 2, 5 and 9, and the low two bits of the sum. Version 6
 * bytecode has no integers, so the shifts are divisions that are floored, which
 * is exact for a whole number divided by a power of two. Each term is reduced
 * modulo 4 before they are added, so the sum stays small enough to be exact
 * however long the player has been connected.
 */
static float WeaponState_AxeEntry(void)
{
	float ms = floor(ws_predicted.client_time * 1000);
	float pick;

	pick = WeaponState_Mod4(ms) + WeaponState_Mod4(floor(ms / 4))
		+ WeaponState_Mod4(floor(ms / 32)) + WeaponState_Mod4(floor(ms / 512));
	pick = WeaponState_Mod4(pick);

	if (pick == 1 || pick == 3)
		return 5;

	return 1;
}

static void WeaponState_Attack(float buttons)
{
	float idx = ws_predicted.weapon_index;
	float flags;

	if (ws_predicted.client_time < ws_predicted.attack_finished)
		return;
	if (!(buttons & BUTTON_ATTACK))
		return;

	// The hook has no states. Held down it attacks ten times a second, and
	// only the first of those throws it. A hook we do not predict is not thrown
	// here, but holds up a switch all the same.
	if (idx == WEAPON_HOOK)
	{
		ws_predicted.attack_finished = ws_predicted.client_time + HOOK_ATTACK_TIME;

		if (replay_hook)
			WeaponState_HookFinished(Hook_Attack(ws_predicted.client_time));

		return;
	}

	if (current_ammo < 1 || WeaponState_Discharges(idx))
		return;

	// State 0 is where every weapon is entered: the idle state it returns to
	// between shots, and the one it fires from. Not being an attack entry means
	// this weapon does not fire at all.
	flags = weapons[idx].anim[0].flags;

	if (!(flags & ANIM_ATTACK))
		return;

	// Lightning has no idle state, so firing starts at state 0 itself.
	if (!(flags & ANIM_DEFAULT))
	{
		WeaponState_Enter(0, buttons);
		return;
	}

	if (idx == WEAPON_AXE)
		WeaponState_Enter(WeaponState_AxeEntry(), buttons);
	else
		WeaponState_Enter(weapons[idx].anim[0].next, buttons);

	ws_predicted.attack_finished = ws_predicted.client_time
		+ Weapon_AttackTime(idx, ws_predicted.predflags);
}

// ==========================================================================
// Replay
// ==========================================================================

static void WeaponState_Step(void)
{
	/*
	 * The server has switched prediction off, usually because the round has not
	 * started. Keep the clock moving and hold the weapon closed.
	 */
	if (!replay_allowed)
	{
		ws_predicted.client_time += input_timelength;
		ws_predicted.impulse = 0;
		ws_predicted.attack_finished = max(ws_predicted.attack_finished,
		                                   ws_predicted.client_time + ATTACK_HOLDOFF);
		return;
	}

	if (!player_playable)
	{
		// Dead or spectating: nothing is fired, and the next state brings the clock.
		ws_predicted.impulse = 0;
		ws_predicted.attack_finished = ws_predicted.client_time + ATTACK_HOLDOFF;
		return;
	}

	float buttons = input_buttons;
	if (ws_predicted.predflags & PRDFL_HOLDFIRE)
		buttons -= buttons & BUTTON_ATTACK;

	ws_predicted.client_time += input_timelength;

	if (input_impulse)
		ws_predicted.impulse = input_impulse;

	/*
	 * Just after respawning the server discards attacks and switches. The time
	 * since the spawn is held against the guard, not the clock against the
	 * guard's end: the server adds in double precision, and only the difference
	 * of two clocks this close is exact in single, so only that way is a command
	 * that ends right on the mark taken here as it is there.
	 */
	if (ws_predicted.client_time - respawn_clock < RESPAWN_GUARD)
		return;

	if (ws_predicted.client_time > ws_predicted.attack_finished
		&& current_ammo < 1)
	{
		WeaponState_RunDry();
	}

	WeaponState_Think(buttons);

	if (ws_predicted.impulse)
	{
		// A blocked switch stays queued, and the old weapon does not fire on a
		// frame where one is waiting.
		if (WeaponState_Switch(ws_predicted.impulse) == SWITCH_BLOCKED)
			return;

		ws_predicted.impulse = 0;
	}

	WeaponState_Attack(buttons);
}

static void WeaponState_KeepPose(float f)
{
	float slot = f & PRED_MASK;

	pose_command[slot] = f;
	pose_clock[slot] = ws_predicted.client_time;
	pose_weapon[slot] = ws_predicted.weapon_index;
	pose_frame[slot] = ws_predicted.frame;
	pose_from[slot] = ws_predicted.pose_prev;
	pose_start[slot] = ws_predicted.pose_time;
}

/*
 * The snapshot does not say when its frame came up. The replay knows where it
 * had the same one, and otherwise the blend goes from the wrong pose to it.
 */
static void WeaponState_BasePose(void)
{
	float oldest = max(0, ws_state_frame - PRED_MASK);
	float f = ws_state_frame;
	float slot, known;
	float hook = (replay_hook && WeaponState_HookInHand());

	// on a local server it is newer than the last replay: go on from the end of that
	while (f > oldest && pose_command[f & PRED_MASK] != f)
		f--;

	slot = f & PRED_MASK;
	known = ((pose_command[slot] == f)
		&& (pose_weapon[slot] == ws_predicted.weapon_index));

	// the hook's frames are our own, whatever the server's hook is showing
	if (known && hook)
		ws_predicted.frame = pose_frame[slot];

	ws_predicted.pose_prev = ws_predicted.frame;
	ws_predicted.pose_time = ws_predicted.client_time;

	if (known && pose_frame[slot] == ws_predicted.frame)
	{
		ws_predicted.pose_prev = pose_from[slot];
		ws_predicted.pose_time = pose_start[slot];
	}
	else if (known)
	{
		ws_predicted.pose_prev = pose_frame[slot];
	}

	// a scheduled state was entered one blend before it runs out
	if (ws_predicted.client_nextthink && !hook)
		ws_predicted.pose_time = ws_predicted.client_nextthink - 1 / VIEWMODEL_BLEND_RATE;

	WeaponState_KeepPose(ws_state_frame);
}

/*
 * A command has gone from this weapon and frame to what ws_predicted has. It is
 * blended from there, whatever came and went within the command.
 */
static void WeaponState_StepPose(float weapon, float frame, float since)
{
	if (weapon != ws_predicted.weapon_index)
	{
		ws_predicted.pose_prev = ws_predicted.frame;
		ws_predicted.pose_time = ws_predicted.client_time;
	}
	else if (frame != ws_predicted.frame)
	{
		ws_predicted.pose_prev = frame;
	}
	else
	{
		ws_predicted.pose_time = since;
	}
}

// The snapshot's own pose, for a frame on which nothing is replayed.
static void WeaponState_ShowSnapshot(void)
{
	shown_weapon = ws_server.weapon_index;
	shown_frame = ws_server.frame;
	shown_prev = ws_server.frame;
	shown_blend = 1;
}

/*
 * The view model runs a command or more behind the newest, as the effects do,
 * and between two commands by as much of the next one as there is. So a pose is
 * known before the clock comes to it, and starts as the one before it ends.
 */
static void WeaponState_ShowPose(float pending)
{
	float newest = clientcommandframe - 1;
	float f = max(newest - max(autocvar_cl_predict_buffer, 1), min(ws_state_frame, newest - 1));
	float slot = f & PRED_MASK;
	float next = (f + 1) & PRED_MASK;
	float clock;

	if (pose_command[next] != f + 1)
	{
		WeaponState_ShowSnapshot();
		return;
	}

	clock = pose_clock[next];

	if (pose_command[slot] == f)
	{
		clock = min(clock, pose_clock[slot] + pending);

		if (pose_start[next] <= clock)
			slot = next;
	}
	else
	{
		slot = next;
	}

	shown_weapon = pose_weapon[slot];
	shown_frame = pose_frame[slot];
	shown_prev = pose_from[slot];
	shown_blend = bound(0, (clock - pose_start[slot]) * VIEWMODEL_BLEND_RATE, 1);
}

// what the last replay went by; see WeaponState_ReplayStands
static float done_frame, done_acked, done_playable;

/*
 * Whether the whole commands would be replayed to where the last replay left
 * them. They come far less often than frames are drawn, and with no new one and
 * no news from the server only the one still being put together has changed. A
 * splash about to land, a hook and a mover the player stands on go by more than
 * that, and one that moves may carry or stop them in any command, so with
 * those all of it is done again.
 */
static float WeaponState_ReplayStands(void)
{
	float same;

	same = (!replay_news
	        && done_frame == clientcommandframe
	        && done_acked == servercommandframe
	        && done_playable == player_playable
	        && !Knock_Pending()
	        && !Move_Riding()
	        && !WeaponState_HookInHand()
	        && !Hook_Out());

	replay_news = FALSE;
	done_frame = clientcommandframe;
	done_acked = servercommandframe;
	done_playable = player_playable;

	// every operand of an && is worked out, and this one goes through them all
	if (same)
		same = !Mover_Moving();

	return same;
}

/*
 * The replay: on top of the snapshot, every command the server has not seen,
 * with the player moved over each. Where the weapon is not predicted the
 * player still is moved; see Move_ReplayAlone.
 */
void WeaponState_Replay(void)
{
	float threshold, pending, effects;
	float was_weapon, was_frame, was_since;

	// The weapon is not predicted: the engine draws the gun and plays every sound.
	if (!Pred_WeaponEnabled() || !ws_have_state)
	{
		Move_ReplayAlone();
		return;
	}

	/*
	 * The player has just become playable again but every snapshot we hold
	 * predates that. Replaying now would animate, and fire the effects of, a
	 * shot belonging to the previous life.
	 */
	if (ws_stale)
	{
		WeaponState_ShowSnapshot();
		Move_ReplayAlone();
		return;
	}

	// Too far behind to reconstruct: the input ring has wrapped.
	if (clientcommandframe - ws_state_frame >= PRED_MASK)
	{
		WeaponState_ShowSnapshot();
		Move_ReplayAlone();
		return;
	}

	if (WeaponState_ReplayStands())
	{
		pending = 0;
		Move_Resume();
		if (Pred_InputState(clientcommandframe))
		{
			pending = input_timelength;
			Move_Step(clientcommandframe);
		}
		Move_ReplayEnd();
		Hook_ReplayEnd();
		WeaponState_ShowPose(pending);
		return;
	}

	/*
	 * Delay the effects to match the animation when there is enough input
	 * buffered. With only one or two commands out, the server can beat us
	 * to the shot. Show its effects now even if the pose follows a command later.
	 */
	threshold = bound(ws_state_frame + 1,
	                  clientcommandframe - (autocvar_cl_predict_buffer + 1),
	                  clientcommandframe - 1);
	if (clientcommandframe - 1 - ws_state_frame <= 2)
		threshold = clientcommandframe - 1;

	ws_predicted = ws_server;
	WeaponState_UpdateAmmo();
	replay_allowed = Pred_ServerAllows(ws_server.predflags);
	replay_hook = Hook_Predictable();
	WeaponState_BasePose();
	Move_ReplayBegin(ws_state_frame);
	Hook_ReplayBegin();
	Knock_ReplayBegin(ws_predicted.client_time);

	// A frame that is still being assembled has not been sent, so it is left for below.
	for (float f = ws_state_frame + 1; f < clientcommandframe; f++)
	{
		if (!Pred_InputState(f))
			break;

		replay_frame = f;
		was_weapon = ws_predicted.weapon_index;
		was_frame = ws_predicted.frame;
		was_since = ws_predicted.pose_time;
		effects = (f <= threshold);
		// QuakeC's = binds tighter than &&: without the outer parentheses
		// these would assign effects alone.
		frame_may_sound = (effects && (f > last_sound_frame));
		frame_may_projectile = (effects && (f > last_projectile_frame));

		/*
		 * The hook goes round the weapon as it does on the server: what it does
		 * to the player before they move, their movement, the weapon once they
		 * have moved, and then the hook's own flight. A splash due by the
		 * clock the command starts with lands before all of that, and its
		 * explosion is shown with what the command before it has to show.
		 */
		Hook_SetFrame(f, effects);
		Knock_Apply(f, ws_predicted.client_time, (f - 1) <= threshold);
		// on the clock the command ends with, which the weapon is yet to move on to
		WeaponState_HookFinished(Hook_PreMove(WeaponState_HookInHand(),
		                                      ws_predicted.client_time + input_timelength));

		Move_Step(f);

		if (Move_Teleported() && WeaponState_HookInHand())
		{
			WeaponState_HookFinished(Hook_Teleported(ws_predicted.client_time
			                                         + input_timelength));
		}

		WeaponState_Step();

		WeaponState_HookFinished(Hook_PostMove(WeaponState_HookInHand(),
		                                       ws_predicted.client_time));

		if (replay_hook && WeaponState_HookInHand())
			WeaponState_Pose(Hook_ViewFrame());

		WeaponState_StepPose(was_weapon, was_frame, was_since);
		WeaponState_KeepPose(f);
	}

	frame_may_sound = FALSE;
	frame_may_projectile = FALSE;
	Move_Keep();
	pending = 0;

	/*
	 * The frame being assembled fires nothing, but it has moved the player as
	 * far as it has got. So the player and the hook follow it too.
	 */
	if (Pred_InputState(clientcommandframe))
	{
		pending = input_timelength;
		Hook_SetFrame(clientcommandframe, FALSE);
		Knock_Apply(clientcommandframe, ws_predicted.client_time,
		            (clientcommandframe - 1) <= threshold);
		Hook_PreMove(WeaponState_HookInHand(), ws_predicted.client_time + input_timelength);
		Move_Step(clientcommandframe);
		Hook_PostMove(WeaponState_HookInHand(),
		              ws_predicted.client_time + input_timelength);
	}

	Move_ReplayEnd();
	Hook_ReplayEnd();
	WeaponState_ShowPose(pending);

	if (autocvar_cl_predict_debug > 1)
	{
		print(sprintf("wpred: %g..%g thr %g idx %g frame %g from %g blend %g\n",
		               ws_state_frame + 1, clientcommandframe - 1, threshold,
		               shown_weapon, shown_frame, shown_prev, shown_blend));
	}
}

// ==========================================================================
// Presentation
// ==========================================================================

// Everything that would make the engine hide its own gun, plus the cases where
// we have nothing trustworthy to show.
static float WeaponState_Visible(void)
{
	float shown = cvar("r_drawviewmodel");

	if (!Pred_WeaponEnabled())
		return FALSE;
	if (!ws_have_state || ws_stale)
		return FALSE;
	if (!player_playable)
		return FALSE;
	if (!Weapon_Valid(shown_weapon))
		return FALSE;
	if (!Pred_ServerAllows(ws_server.predflags))
		return FALSE;
	if (shown_weapon == WEAPON_HOOK && !Hook_Predictable())
		return FALSE;
	if (!shown || (engine_is_ezquake && shown == 2 && cvar("fov") > 90))
		return FALSE;
	if ((Player_Items() & IT_INVISIBILITY)
		&& !cvar(engine_is_ezquake ? "r_drawviewmodel_invisible" : "r_drawviewmodelinvis"))
	{
		return FALSE;
	}

	return TRUE;
}

static float WeaponState_Preselecting(void)
{
	return cvar("cl_weaponpreselect") && cvar("r_viewpreselgun");
}

/*
 * Between shots the engine shows the gun picked with cl_weaponpreselect, for
 * those who set r_viewpreselgun, and only it knows which that is. It is left to
 * draw once the server's gun is at rest too, and has been for as long as a blend
 * takes: the engine animates by the server's frame, and would show the end of
 * our last shot over again.
 */
static float WeaponState_EnginePreselects(void)
{
	if (shown_frame || ws_server.frame)
		vw_resttime = cltime + 1 / VIEWMODEL_BLEND_RATE;

	if (cltime <= vw_resttime)
		return FALSE;

	return WeaponState_Preselecting();
}

// Returns true when we are drawing the gun ourselves.
float WeaponState_Present(void)
{
	float mdl, items;

	if (!WeaponState_Visible())
	{
		viewweapon.modelindex = 0;
		return FALSE;
	}

	if (WeaponState_EnginePreselects())
	{
		viewweapon.modelindex = 0;
		return FALSE;
	}

	mdl = Weapon_ModelIndex(shown_weapon);

	// Until the engine takes over, the gun that fired stays up: the one in hand
	// may be another by now, put there by cl_weaponhide, and is not to be seen.
	if (!shown_frame && viewweapon.modelindex && WeaponState_Preselecting())
		mdl = viewweapon.modelindex;

	if (!mdl)
	{
		viewweapon.modelindex = 0;
		return FALSE;
	}

	viewweapon.modelindex = mdl;
	viewweapon.frame = shown_frame;
	viewweapon.frame2 = shown_prev;
	viewweapon.lerpfrac = 1 - shown_blend;

	/*
	 * A view model entity is positioned in view space. The engine applies its
	 * own bob, but the user's gun offsets are ours to reproduce.
	 */
	viewweapon.origin = [cvar("cl_gunz"), -cvar("cl_gunx"), -cvar("cl_guny")];
	viewweapon.angles = [cvar("cl_gunanglex"), cvar("cl_gunangley"),
	                     cvar("cl_gunanglez")];

	// ezQuake tints its own gun by the powerups; its effect bits are the server's
	if (engine_is_ezquake)
	{
		items = Player_Items();
		viewweapon.effects = ((items & IT_QUAD) ? SVEF_BLUE : 0)
			| ((items & IT_INVULNERABILITY) ? SVEF_RED : 0)
			| ((items & IT_SUIT) ? SVEF_GREEN : 0);
	}

	addentity(viewweapon);
	return TRUE;
}
