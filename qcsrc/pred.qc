/*
 * Whether we are predicting at all, and the per-frame state the other modules
 * ask about: where the player was, whether they are in play, and the gravity
 * their grenades fall under.
 */

/*
 * Whether the server runs the antilag that all of this goes with. Without it
 * the server sends nothing to predict from, and everything is left to the
 * engine as if this program were not there.
 */
float Pred_Antilag(void)
{
	return serverkey("sv_antilag") == "1";
}

// Whether the player's weapon is predicted.
float Pred_WeaponEnabled(void)
{
	if (autocvar_cl_nopred_weapon)
		return FALSE;

	// A demo has no input frames to replay and no local player to predict for.
	if (isdemo())
		return FALSE;

	if (intermission)
		return FALSE;

	return Pred_Antilag();
}

/*
 * Whether the server lets us predict this weapon state.
 *
 * Instagib's coilgun changes the shotgun's refire delay, and with custom
 * models its model and sound too. The flag does not say which instagib mode
 * it is, and the delays differ between them, so the engine is left to draw
 * the gun. The server also switches prediction off for a player holding the
 * haste rune, whose refire depends on a server cvar.
 */
float Pred_ServerAllows(float predflags)
{
	if (predflags == PRDFL_FORCEOFF)
		return FALSE;

	if (predflags & PRDFL_COILGUN)
		return FALSE;

	return TRUE;
}

/*
 * The server publishes its gravity as a stat. A server that does not leaves
 * the stat at zero, which no server runs as its gravity, so zero keeps the
 * stock value.
 */
void Pred_UpdateGravity(void)
{
	float g = getstatf(STAT_KTX_GRAVITY);

	sv_gravity = g ? g : DEFAULT_GRAVITY;
}

// ==========================================================================
// Predicted origin history
//
// A projectile has to leave from where the player was on the frame that fired
// it, which may be a few frames back. The engine only ever exposes its
// prediction for the present, so we keep a short history of it.
// ==========================================================================

static vector	origin_hist[PRED_BACKUP];
static float	origin_hist_frame[PRED_BACKUP];
static float	origin_hist_time[PRED_BACKUP];	// the server time shown as the frame was first seen
static float	round_trip;		// how much later than that the server had run the last one it ran

float Mover_Time(void);	// from mover.qc

void Pred_RecordOrigin(void)
{
	float slot = clientcommandframe & PRED_MASK;

	if (origin_hist_frame[slot] != clientcommandframe)
		origin_hist_time[slot] = Mover_Time();

	// with what the replay moved the player by on the last frame; see move.qc
	origin_hist[slot] = pmove_org + move_view_shift;
	origin_hist_frame[slot] = clientcommandframe;
}

vector Pred_OriginForFrame(float f)
{
	float slot = f & PRED_MASK;

	// At low frame rates some input frames never got sampled; the present
	// position is the closest thing we have.
	if (origin_hist_frame[slot] != f)
		return pmove_org;

	return origin_hist[slot];
}

// The server has run this command, as its word on it that has just arrived says.
void Pred_Acknowledged(float f)
{
	float slot = f & PRED_MASK;

	if (origin_hist_frame[slot] == f)
		round_trip = time - origin_hist_time[slot];
}

/*
 * How long before the present the server runs a command, on its own clock; less
 * than nothing for one it has yet to run.
 */
float Pred_SinceRun(float f)
{
	float slot = f & PRED_MASK;

	if (origin_hist_frame[slot] != f)
		return (clientcommandframe - f) * input_timelength - round_trip;

	return Mover_Time() - origin_hist_time[slot] - round_trip;
}

// ==========================================================================
// Player status
// ==========================================================================

float player_playable;	// alive, in play, not spectating

// The item bits the player is carrying. QuakeWorld packs four bits of
// serverflags at the top of STAT_ITEMS, so the low 24 are the player's own;
// the grappling hook is the highest of them.
float Player_Items(void)
{
	return getstatbits(STAT_ITEMS, 0, 24);
}

/*
 * Refresh player_playable. Returns true on the frame the player comes back into
 * play, by respawning or by stopping spectating, which is the moment everything
 * predicted for the previous life has to be thrown away.
 */
float Pred_UpdatePlayer(void)
{
	float was_playable = player_playable;

	player_playable = TRUE;

	if (getstatf(STAT_HEALTH) <= 0)
		player_playable = FALSE;
	if (intermission)
		player_playable = FALSE;
	if (getplayerkeyfloat(player_localnum, "*spectator"))
		player_playable = FALSE;

	return player_playable && !was_playable;
}

// ==========================================================================
// Commands on their way as the player respawns
//
// The server faces a player who respawns the way the spawn point does, and
// runs the commands they had sent before they were told of it facing that way
// as well; see SV_RotateCmd() in its sv_user.c. ezQuake turns its own copy of
// those commands, but not the one a csprogs gets, so it is done here: replayed
// facing the old way, the player would be seen going there and pulled back.
// ==========================================================================

static float	respawn_frame;	// the newest command sent before the turn was known
static float	respawn_yaw;
static float	turn_time;
static float	turn_frame;
static float	turn_yaw;

// A living player can be respawned at match start. Only accept an angle
// while alive if the same update also brings a new weapon generation.
void Pred_ConfirmTurn(void)
{
	if (turn_frame && turn_time == cltime)
	{
		respawn_frame = turn_frame;
		respawn_yaw = turn_yaw;
		turn_frame = 0;
	}
}

// The server turns the player.
void Pred_Turned(vector angles)
{
	if (!engine_is_ezquake || !cvar("cl_pext_lagteleport"))
		return;

	turn_time = cltime;
	turn_frame = clientcommandframe - 1;
	turn_yaw = angles_y;
	if (!player_playable)
		Pred_ConfirmTurn();
}

// getinputstate(), with the command as the server runs it.
float Pred_InputState(float f)
{
	if (!getinputstate(f))
		return FALSE;

	if (f <= respawn_frame)
		input_angles_y = respawn_yaw;

	return TRUE;
}
