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
	float	predflags;
	float	ping;
	float	next_index;		// the weapon that comes in hand once this one has run dry
	float	nails_spent;	// by shots replayed on top of the snapshot; never sent
	float	cells_spent;	// ... and by the bolts
} wstate_t;

wstate_t	ws_server;		// the last snapshot the server sent
static wstate_t	ws_predicted;	// scratch, rebuilt from ws_server every view frame
static wstate_t	ws_presented;	// what the view model actually shows

static float	ws_have_state;		// a snapshot has arrived
static float	ws_state_frame;		// input frame the snapshot already accounts for
static float	ws_stale;			// holding a snapshot from a previous life
static float	weapon_generation;	// respawn counter, -1 until the first snapshot
static float	respawn_clock;		// client_time at the last spawn; see RESPAWN_GUARD
static float	lg_twidth;			// lightning sound may retrigger from this client_time

// The view model interpolates between two poses; this stamps the swap.
static float	vw_lerptime;
static float	vw_resttime;		// until when a blend to rest may still show
static float	vw_preselected;		// the engine drew the gun last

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
	vw_lerptime = 0;
	vw_resttime = 0;
}

// The lightning gun owns two pieces of state outside the snapshot: its sound
// cadence and the predicted bolt.
static void WeaponState_ResetLightning(void)
{
	lg_twidth = 0;
	Beam_Clear();
}

/*
 * Show a state's frame. A negative one in the table means "cycle", counting up
 * to its magnitude and starting again at 1.
 */
static void WeaponState_SetFrame(float frame)
{
	if (frame >= 0)
	{
		ws_predicted.frame = frame;
		return;
	}

	ws_predicted.frame++;

	if (ws_predicted.frame > -frame)
		ws_predicted.frame = 1;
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
	if (Weapon_ItemFlag(ws_server.weapon_index) != IT_AXE)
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
		vw_lerptime = 0;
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

// Whether the player could switch to this weapon: they have to be carrying it
// and hold enough of what it fires.
static float WeaponState_CanSelect(float idx)
{
	if (!(Player_Items() & weapons[idx].itemflag))
		return FALSE;

	return WeaponState_Left(weapons[idx].ammo) >= weapons[idx].ammo_min;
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

static float WeaponState_HookInHand(void)
{
	return Weapon_ItemFlag(ws_predicted.weapon_index) == IT_HOOK;
}

/*
 * The next weapon the player can use, or the one before; see
 * CycleWeaponCommand. The hook is between the axe and the shotgun.
 */
static float WeaponState_Cycle(float forward)
{
	float idx = ws_predicted.weapon_index;

	for (float i = 1; i < weapons.length; i++)
	{
		if (forward)
			idx = (idx == 1) ? 9 : (idx == 9) ? 2 : (idx == 8) ? 1 : idx + 1;
		else
			idx = (idx == 2) ? 9 : (idx == 9) ? 1 : (idx <= 1) ? 8 : idx - 1;

		if (WeaponState_CanSelect(idx))
			return idx;
	}

	return 0;
}

static void WeaponState_Take(float idx)
{
	// the time its sound may be heard again at is kept, as on the server
	// The switch is replayed until the server has seen it; by then the bolt may
	// be that of a later shot, with the gun taken up again.
	if (frame_may_projectile && Weapon_ItemFlag(ws_predicted.weapon_index) == IT_LIGHTNING)
		Beam_Clear();

	ws_predicted.weapon_index = idx;
	WeaponState_Unschedule();
	ws_predicted.frame = 0;
}

/*
 * What they hold has run dry, and the server puts another weapon in the
 * player's hands. It has said which with the last snapshot, for what they held
 * then; if there is nothing left for that one either, it is left to its word.
 */
static void WeaponState_RunDry(void)
{
	if (WeaponState_CanSelect(ws_predicted.next_index))
		WeaponState_Take(ws_predicted.next_index);
}

static float WeaponState_Switch(float impulse)
{
	float idx, hook;
	float cycle = (impulse == 10 || impulse == 12);

	// The server refuses to switch until the current animation finishes, and
	// remembers the impulse until then. Only the hook can be had at once.
	if (ws_predicted.client_time < ws_predicted.attack_finished && impulse != 22)
		return SWITCH_BLOCKED;

	idx = cycle ? WeaponState_Cycle(impulse == 10) : Weapon_ForImpulse(impulse);

	// In CTF, choosing the axe with the axe in hand chooses the hook.
	if (!cycle && idx && weapons[idx].itemflag == IT_AXE
		&& Weapon_ItemFlag(ws_predicted.weapon_index) == IT_AXE)
	{
		hook = Weapon_ForItem(IT_HOOK);

		if (hook && WeaponState_CanSelect(hook))
			idx = hook;
	}
	else if (!cycle && idx && weapons[idx].itemflag == IT_HOOK && !WeaponState_HookInHand())
	{
		// Asking for the hook by name with another weapon in hand calls back
		// one that is out, before the server looks at whether it is carried.
		WeaponState_HookFinished(Hook_Selected(ws_predicted.client_time));
	}

	if (!idx)
		return SWITCH_UNRESOLVED;

	if (!WeaponState_CanSelect(idx))
		return SWITCH_UNRESOLVED;

	if (ws_predicted.weapon_index == idx)
		return SWITCH_APPLIED;

	WeaponState_Take(idx);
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
	anim_t anim = weapons[idx].anim[a];
	float flags = anim.flags;
	float chan = (flags & ANIM_SOUNDAUTO) ? CHAN_AUTO : CHAN_WEAPON;

	if ((flags & ANIM_LTIME) && ws_predicted.client_time < lg_twidth)
		return;

	Sound_PlayPredictedWeapon(anim.sound, chan, idx);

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
				Sound_PlayPredictedWeapon(anim.sound2, CHAN_WEAPON, idx);
				lg_twidth = ws_predicted.client_time + LG_SOUND_WINDOW;
			}
		}
		else
		{
			Sound_PlayPredictedWeapon(anim.sound2, CHAN_WEAPON, idx);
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
	anim_t anim = weapons[idx].anim[a];
	float flags = anim.flags;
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
	float item = weapons[idx].itemflag;
	float nails, nailgun;

	// the last shell in a super shotgun goes as the shotgun's would
	if (item == IT_SUPER_SHOTGUN && ws_predicted.ammo[AMMO_SHELLS] == 1)
		return Weapon_ForItem(IT_SHOTGUN);

	if (!(flags & ANIM_PROJECTILE))
		return idx;
	if (item != IT_NAILGUN && item != IT_SUPER_NAILGUN)
		return idx;

	nails = ws_predicted.ammo[AMMO_NAILS] - ws_predicted.nails_spent;

	if (item == IT_SUPER_NAILGUN && nails >= 2)
	{
		ws_predicted.nails_spent += 2;
		return idx;
	}

	ws_predicted.nails_spent += 1;

	if (item == IT_SUPER_NAILGUN)
	{
		nailgun = Weapon_ForItem(IT_NAILGUN);

		if (nailgun)
			return nailgun;
	}

	return idx;
}

// Whether the weapon has nothing left to fire.
static float WeaponState_Dry(float idx)
{
	float pool = weapons[idx].ammo;

	if (weapons[idx].itemflag == IT_GRENADE_LAUNCHER && (ws_predicted.predflags & PRDFL_NOGRENADES))
		return TRUE;

	return pool != AMMO_NONE && WeaponState_Left(pool) < 1;
}

// Whether the weapon lets all of its cells go at once where the player is now.
// The server shows that; it is no shot.
static float WeaponState_Discharges(float idx)
{
	return weapons[idx].itemflag == IT_LIGHTNING && (ws_predicted.predflags & PRDFL_DISCHARGE)
		&& Move_Submerged();
}

static void WeaponState_Enter(float a, float buttons)
{
	float idx = ws_predicted.weapon_index;

	if (a < 0 || a >= weapons[idx].anim_count)
	{
		WeaponState_Unschedule();
		return;
	}

	anim_t anim = weapons[idx].anim[a];
	float flags = anim.flags;

	// The idle state ends the animation.
	if (a == 0 && (flags & ANIM_DEFAULT))
	{
		WeaponState_Unschedule();
		if (anim.frame >= 0)
			ws_predicted.frame = anim.frame;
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
		 * attack entry rather than an idle one, so it simply stops, at rest.
		 */
		if (weapons[idx].anim[anim.alt].flags & ANIM_DEFAULT)
		{
			WeaponState_Enter(anim.alt, buttons);
		}
		else
		{
			WeaponState_Unschedule();
			ws_predicted.frame = 0;
		}
		return;
	}

	if (flags & ANIM_BRANCH)
	{
		if (WeaponState_Discharges(idx))
		{
			WeaponState_Unschedule();
			ws_predicted.frame = 0;
			return;
		}

		if (WeaponState_Dry(idx))
		{
			WeaponState_Unschedule();
			ws_predicted.frame = 0;
			WeaponState_RunDry();
			ws_predicted.attack_finished = ws_predicted.client_time + LG_ATTACK_TIME;	// and the nailguns'
			return;
		}
	}

	WeaponState_PlayEffects(WeaponState_FiredAs(idx, flags), a);

	if (flags & ANIM_LGBEAM)
		ws_predicted.cells_spent++;

	WeaponState_SetFrame(anim.frame);

	if (flags & ANIM_ATTACK)
	{
		if (weapons[idx].itemflag == IT_LIGHTNING)
			ws_predicted.attack_finished = ws_predicted.client_time + LG_ATTACK_TIME;
		else
			ws_predicted.attack_finished = ws_predicted.client_time
				+ Weapon_AttackTime(idx, ws_predicted.predflags);
	}

	ws_predicted.client_thinkindex = anim.next;

	if (anim.len)
		ws_predicted.client_nextthink = ws_predicted.client_time + anim.len;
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
	if (a < 0 || a >= weapons[idx].anim_count)
		return;
	if (ws_predicted.client_time < ws_predicted.client_nextthink)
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
	anim_t entry = weapons[idx].anim[0];

	if (ws_predicted.client_time < ws_predicted.attack_finished)
		return;
	if (!(buttons & BUTTON_ATTACK))
		return;

	// The hook has no states. Held down it attacks ten times a second, and
	// only the first of those throws it.
	if (weapons[idx].itemflag == IT_HOOK)
	{
		ws_predicted.attack_finished = ws_predicted.client_time + HOOK_ATTACK_TIME;
		WeaponState_HookFinished(Hook_Attack(ws_predicted.client_time));
		return;
	}

	if (WeaponState_Dry(idx) || WeaponState_Discharges(idx))
		return;

	// State 0 is where every weapon is entered: the idle state it returns to
	// between shots, and the one it fires from. Not being an attack entry means
	// this weapon does not fire at all.
	if (!(entry.flags & ANIM_ATTACK))
		return;

	// Lightning has no idle state, so firing starts at state 0 itself.
	if (!(entry.flags & ANIM_DEFAULT))
	{
		WeaponState_Enter(0, buttons);
		return;
	}

	if (weapons[idx].itemflag == IT_AXE)
		WeaponState_Enter(WeaponState_AxeEntry(), buttons);
	else
		WeaponState_Enter(entry.next, buttons);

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
	 * started, or the hook is in hand and is not one we predict. Keep the clock
	 * moving and hold the weapon closed.
	 */
	if (!Pred_ServerAllows(ws_predicted.predflags)
		|| (WeaponState_HookInHand() && !Hook_Predictable()))
	{
		ws_predicted.client_time += input_timelength;
		ws_predicted.impulse = 0;
		ws_predicted.attack_finished = max(ws_predicted.attack_finished,
		                                   ws_predicted.client_time + ATTACK_HOLDOFF);
		return;
	}

	if (!player_playable)
	{
		// Dead or spectating: the weapon clock does not advance at all.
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
		&& WeaponState_Dry(ws_predicted.weapon_index))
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

// what the last replay went by; see WeaponState_ReplayStands
static float done_frame, done_acked, done_playable;

/*
 * Whether the whole commands would be replayed to where the last replay left
 * them. They come far less often than frames are drawn, and with no new one and
 * no news from the server only the one still being put together has changed. A
 * splash about to land, a hook and a mover the player stands on go by more than
 * that, so with those all of it is done again.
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
	        && !WeaponState_HookInHand());

	replay_news = FALSE;
	done_frame = clientcommandframe;
	done_acked = servercommandframe;
	done_playable = player_playable;

	return same;
}

/*
 * The replay: on top of the snapshot, every command the server has not seen,
 * with the player moved over each. Where the weapon is not predicted the
 * player still is moved; see Move_ReplayAlone.
 */
void WeaponState_Replay(void)
{
	float threshold, last_shown, newest;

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
		ws_presented = ws_server;
		Move_ReplayAlone();
		return;
	}

	// Too far behind to reconstruct: the input ring has wrapped.
	if (clientcommandframe - ws_state_frame >= PRED_MASK)
	{
		ws_presented = ws_server;
		Move_ReplayAlone();
		return;
	}

	if (WeaponState_ReplayStands())
	{
		Move_Resume();
		if (Pred_InputState(clientcommandframe))
			Move_Step(clientcommandframe);
		Move_ReplayEnd();
		Hook_ReplayEnd();
		return;
	}

	/*
	 * Effects and the shown animation lag the newest prediction slightly, so a
	 * shot's sound, its projectile and its animation all appear together rather
	 * than the animation running ahead of the rest.
	 *
	 * With a ping of a command or two the server's word on a shot comes before
	 * the lag is over, and the shot would never be shown. So the two commands
	 * after the last one the server has run do not wait.
	 */
	newest = clientcommandframe - 1;
	threshold = bound(ws_state_frame + 1, newest - autocvar_cl_predict_buffer, newest);
	if (newest - ws_state_frame <= 2)
		threshold = newest;

	ws_predicted = ws_server;
	ws_presented = ws_server;
	Move_ReplayBegin(ws_state_frame);
	Hook_ReplayBegin();
	Knock_ReplayBegin(ws_predicted.client_time);
	last_shown = ws_state_frame;

	// A frame that is still being assembled has not been sent, so it is left for below.
	for (float f = ws_state_frame + 1; f <= newest; f++)
	{
		if (!Pred_InputState(f))
			break;

		replay_frame = f;
		// QuakeC's = binds tighter than &&: without the outer parentheses
		// these would assign (f <= threshold) alone.
		frame_may_sound = ((f <= threshold) && (f > last_sound_frame));
		frame_may_projectile = ((f <= threshold) && (f > last_projectile_frame));

		/*
		 * The hook goes round the weapon as it does on the server: what it does
		 * to the player before they move, their movement, the weapon once they
		 * have moved, and then the hook's own flight. A splash due by the
		 * clock the command starts with lands before all of that, and its
		 * explosion is shown with what the command before it has to show.
		 */
		Hook_SetFrame(f, f <= threshold);
		Knock_Apply(f, ws_predicted.client_time, (f - 1) <= threshold);
		// the hook goes by the clock the command ends with, unlike a splash
		WeaponState_HookFinished(Hook_PreMove(WeaponState_HookInHand(),
		                                      ws_predicted.client_time
		                                      + input_timelength));

		Move_Step(f);

		// on the clock the command ends with, which the weapon is yet to move on to
		if (Move_Teleported() && WeaponState_HookInHand())
		{
			WeaponState_HookFinished(Hook_Teleported(ws_predicted.client_time
			                                         + input_timelength));
		}

		WeaponState_Step();

		WeaponState_HookFinished(Hook_PostMove(WeaponState_HookInHand(),
		                                       ws_predicted.client_time));

		if (WeaponState_HookInHand() && Hook_Predictable())
			ws_predicted.frame = Hook_ViewFrame();

		if (f <= threshold)
		{
			ws_presented = ws_predicted;
			last_shown = f;
		}
	}

	frame_may_sound = FALSE;
	frame_may_projectile = FALSE;
	Move_Keep();

	/*
	 * The frame being assembled fires nothing, but it has moved the player as
	 * far as it has got. So the player and the hook follow it too.
	 */
	if (clientcommandframe > ws_state_frame && Pred_InputState(clientcommandframe))
	{
		Hook_SetFrame(clientcommandframe, FALSE);
		Knock_Apply(clientcommandframe, ws_predicted.client_time,
		            (clientcommandframe - 1) <= threshold);
		Hook_PreMove(WeaponState_HookInHand(),
		             ws_predicted.client_time + input_timelength);
		Move_Step(clientcommandframe);
		Hook_PostMove(WeaponState_HookInHand(),
		              ws_predicted.client_time + input_timelength);
	}

	Move_ReplayEnd();
	Hook_ReplayEnd();

	if (autocvar_cl_predict_debug > 1)
	{
		print(sprintf("wpred: %g..%g thr %g shown %g idx %g frame %g\n",
		               ws_state_frame + 1, newest, threshold,
		               last_shown, ws_presented.weapon_index, ws_presented.frame));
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
	if (!Weapon_Valid(ws_presented.weapon_index))
		return FALSE;
	if (!Pred_ServerAllows(ws_presented.predflags))
		return FALSE;
	if (Weapon_ItemFlag(ws_presented.weapon_index) == IT_HOOK && !Hook_Predictable())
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
	if (ws_presented.frame || ws_server.frame)
		vw_resttime = cltime + 1 / VIEWMODEL_BLEND_RATE;

	if (cltime <= vw_resttime)
		return FALSE;

	return WeaponState_Preselecting();
}

// Returns true when we are drawing the gun ourselves.
float WeaponState_Present(void)
{
	float mdl, pose, items;

	if (!WeaponState_Visible())
	{
		viewweapon.modelindex = 0;
		vw_preselected = FALSE;
		return FALSE;
	}

	if (WeaponState_EnginePreselects())
	{
		viewweapon.modelindex = 0;
		vw_preselected = TRUE;
		return FALSE;
	}

	mdl = Weapon_ModelIndex(ws_presented.weapon_index);
	pose = ws_presented.frame;

	// Until the engine takes over, the gun that fired stays up: the one in hand
	// may be another by now, put there by cl_weaponhide, and is not to be seen.
	if (!pose && viewweapon.modelindex && WeaponState_Preselecting())
		mdl = viewweapon.modelindex;

	if (!mdl)
	{
		viewweapon.modelindex = 0;
		return FALSE;
	}

	// Start a new blend whenever the pose changes. A gun the engine has been
	// showing was at rest.
	if (viewweapon.modelindex != mdl)
	{
		viewweapon.modelindex = mdl;
		viewweapon.frame = pose;
		viewweapon.frame2 = vw_preselected ? 0 : pose;
		vw_lerptime = cltime;
	}
	else if (viewweapon.frame != pose)
	{
		viewweapon.frame2 = viewweapon.frame;
		viewweapon.frame = pose;
		vw_lerptime = cltime;
	}

	vw_preselected = FALSE;
	viewweapon.lerpfrac = bound(0, 1 - (cltime - vw_lerptime) * VIEWMODEL_BLEND_RATE, 1);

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
