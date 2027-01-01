/*
 * Teleporters, gone through in the replay.
 *
 * The server tells of each teleporter that takes whoever touches it: where a
 * player's origin has to be for that, and where and which way it lets them out.
 * A command that leaves the replayed player in one puts them at its exit, as
 * the server will once the command arrives; see Move_Step. What is on the far
 * side is another matter: the server sends what can be seen from where it has
 * the player, so the players and items there turn up a round trip later.
 *
 * The server does not turn the view of a player it has told of them. It is
 * turned here as the replay takes them through, so the commands that follow
 * are already made facing the way out, and the server moves them as the replay
 * does. One the replay does not take them through, with cl_predict_teleport 0
 * or when they are knocked into it by something the replay cannot know of,
 * turns the view once the server's word of it arrives.
 *
 * The server counts the teleporters that have taken the player, and sends the
 * count with where it has them. That says which of them the view has been
 * turned for: one that the replay goes through again on the next frame, or a
 * command later than it first thought, is still the one after the count the
 * replay starts from.
 */

// keep these in step with teleport_player() in the server's triggers.c
const float TELEPORT_SPEED		= 300;	// how fast a teleporter sends a player on
const float TELEPORT_FOG_AHEAD	= 32;	// the flash at the exit is this far in front of it

// The server's own flash and sound for a teleport that was shown here are
// dropped when they come this soon after, this near to where they were shown.
const float TELEPORT_ECHO_TTL	= 1;
const float TELEPORT_ECHO_NEAR	= 64;

.float	is_teleporter;
.float	is_push;		// a jump pad, or the wind; it has a box as well
.vector	push_vel;		// how fast it sends a player
.vector	tele_lo;		// a player whose origin is in this box is taken
.vector	tele_hi;
.vector	tele_exit;		// ... and put here,
.vector	tele_angles;	// facing this way

// One the replay has just gone through still takes it this far outside its box,
// for this long; see Teleport_Take.
const float TELEPORT_HOLD_NEAR	= 16;
const float TELEPORT_HOLD_TIME	= 0.1;

static float	hold_number;		// only this entrance gets the extra reach
static float	hold_until;
static float	hold_frame;		// the command that took them
static float	turned;			// the server's count that the view has been turned up to
static float	replay_count;	// the count as far as the replay has got

/*
 * Every command replayed asks whether it has left the player in a teleporter,
 * and nearly every time they are nowhere near one. So a look through them all
 * that finds none also keeps how far off the nearest is: clear_gap from
 * clear_org, along the axis it is furthest off on, which is no further than it
 * is in a straight line. A player nearer than that to clear_org is in none of
 * them, and the look is not taken again until they are not.
 */
const float TELEPORT_FAR		= 1000000;	// further than any map goes
const float TELEPORT_CLEAR_SLOP	= 1;		// more than the sums can be out by

static float has_push;
static vector push_clear_org;
static float push_clear_gap;
static vector	clear_org;
static float	clear_gap;		// 0 while nothing is known, as when the server tells of one

/*
 * The engine takes the angles for a frame's view before the replay runs, so
 * the frame the view is turned on is drawn facing the way out by hand.
 */
static float	turn_fresh;
static vector	turn_angles;
static float	server_turns;
// The count is a byte. At most 127 turns can be ahead of the server.
static vector	turn_delta[16];

// What the server has yet to send of the last teleport shown here.
static float	echo_until;
static vector	echo_from;		// where the player went in
static vector	echo_fog;		// the flash at the exit
static float	echo_fog_from;	// the flashes and the sounds that are still to come
static float	echo_fog_exit;
static float	echo_sound_from;
static float	echo_sound_exit;

void Teleport_Init(void)
{
	precache_sound("misc/r_tele1.wav");
	precache_sound("misc/r_tele2.wav");
	precache_sound("misc/r_tele3.wav");
	precache_sound("misc/r_tele4.wav");
	precache_sound("misc/r_tele5.wav");
}

void Teleport_Parse(float isnew)
{
	self.tele_lo = Read_Coords();
	self.tele_hi = Read_Coords();
	self.tele_exit = Read_Floats();
	self.tele_angles = Read_Floats();
	self.is_teleporter = TRUE;
	clear_gap = 0;
}

// Whether count a is further on than count b; the server sends them as bytes.
static float Teleport_Ahead(float a, float b)
{
	float d = (a - b) & 255;

	return d && d < 128;
}

/*
 * The trigger of this kind that a player whose origin this is touches, or world.
 * Where they overlap, as the two at the top of aerowalk's shaft do, the server
 * has the player touch them all, and the last decides. It comes to them by
 * their numbers, but for those its area nodes keep apart.
 */
static entity Teleport_At(.float kind, vector org, float near)
{
	float nearest = TELEPORT_FAR;
	float gap;
	vector under, over;
	entity last = world;
	float pad = (kind == is_push);

	if (pad)
	{
		if (vlen(org - push_clear_org) < push_clear_gap)
			return world;
	}
	else if (vlen(org - clear_org) + near < clear_gap)
		return world;

	for (entity t = world; (t = findfloat(t, kind, TRUE)); )
	{
		under = t.tele_lo - org;
		over = org - t.tele_hi;
		gap = max(under_x, under_y, under_z, over_x, over_y, over_z);

		if (near && t.entnum == hold_number && gap <= near)
			return t;

		if (gap <= 0 && (!last || t.entnum > last.entnum))
			last = t;
		if (gap < nearest)
			nearest = gap;
	}
	if (last)
		return last;

	if (pad)
	{
		push_clear_org = org;
		push_clear_gap = nearest - TELEPORT_CLEAR_SLOP;
	}
	else
	{
		clear_org = org;
		clear_gap = nearest - TELEPORT_CLEAR_SLOP;
	}
	return world;
}

// The player's view is turned the way a teleporter lets them out.
static void Teleport_Turn(vector angles)
{
	setproperty(VF_CL_VIEWANGLES, angles);
	turn_angles = angles;
	turn_fresh = TRUE;
}

// The server plays one of five at random, at each end.
static string Teleport_Sample(void)
{
	return sprintf("misc/r_tele%g.wav", 1 + floor(random() * 5));
}

/*
 * The flash and the sound at both ends, as the server makes them. Its own are
 * on their way and are dropped as they arrive; see Teleport_ServerFog.
 * v_forward is the way out.
 */
static void Teleport_Show(vector from, vector exit)
{
	echo_from = from;
	echo_fog = exit + v_forward * TELEPORT_FOG_AHEAD;
	echo_until = cltime + TELEPORT_ECHO_TTL;
	echo_fog_from = TRUE;
	echo_fog_exit = TRUE;
	echo_sound_from = TRUE;
	echo_sound_exit = TRUE;

	te_teleport(echo_from);
	te_teleport(echo_fog);
	pointsound(from, Teleport_Sample(), 1, ATTN_NORM);
	// from the player: the engine still hears from the other end, and drops what
	// is out of earshot there
	sound(viewweapon, CHAN_VOICE, Teleport_Sample(), 1, ATTN_NONE);
}

/*
 * The server's count has arrived with where it has the player. One it has
 * taken them through that the view was not turned for turns it now: the way
 * out of the one whose exit they are nearest, as they have only just left it.
 */
void Teleport_Base(float count, vector org, float isnew)
{
	entity nearest = world;
	float best = 0;
	float d;

	server_turns = count;
	// what the count stood at before this player was ours to turn
	if (isnew)
		turned = count;

	if (!Teleport_Ahead(count, turned))
		return;

	turned = count;

	for (entity t = world; (t = findfloat(t, is_teleporter, TRUE)); )
	{
		d = vlen(t.tele_exit - org);

		if (nearest && d >= best)
			continue;

		nearest = t;
		best = d;
	}

	if (!nearest)
		return;

	Teleport_Turn(nearest.tele_angles);

	if (autocvar_cl_predict_debug)
		print(sprintf("teleport: the server took the player out at %s\n", vtos(nearest.tele_exit)));
}

// A replay starts from where the server had the player at this count.
void Teleport_ReplayBegin(float count)
{
	replay_count = count;
}

/*
 * A command has left the replayed player where they are. If that is in a
 * teleporter they are put at its exit, sent on its way out and off the ground,
 * as the server does it. The first time the replay takes them through one the
 * view turns with them, and the flash and the sound are made.
 *
 * News of the server that has them a few units further back can leave the
 * command that took them just short of the teleporter, and the next one takes
 * them: they would be back at the way in for a frame, and out again. So for a
 * moment the one shown last takes them from a little further off: with the
 * command that took them and those after it, as an earlier one would have them
 * out before their time, and further on than they were shown.
 */
float Teleport_Take(entity e, float frame)
{
	vector from = e.origin;
	entity t;
	float near = 0;

	if (!autocvar_cl_predict_teleport)
		return FALSE;

	if (cltime < hold_until)
	{
		if (frame >= hold_frame && Teleport_Ahead(turned, replay_count))
			near = TELEPORT_HOLD_NEAR;
	}

	t = Teleport_At(is_teleporter, from, near);

	if (!t)
		return FALSE;

	makevectors(t.tele_angles);
	setorigin(e, t.tele_exit);
	e.velocity = v_forward * TELEPORT_SPEED;
	e.flags = e.flags - (e.flags & FL_ONGROUND);

	replay_count = (replay_count + 1) & 255;

	if (Teleport_Ahead(replay_count, turned))
	{
		turned = replay_count;
		hold_number = t.entnum;
		hold_until = cltime + TELEPORT_HOLD_TIME;
		hold_frame = frame;
		turn_delta[turned & 15] = getproperty(VF_CL_VIEWANGLES) - t.tele_angles;
		Teleport_Turn(t.tele_angles);
		Teleport_Show(from, t.tele_exit);

		if (autocvar_cl_predict_debug)
			print(sprintf("teleport: the replay took the player out at %s\n", vtos(t.tele_exit)));
	}

	return TRUE;
}

void Push_Parse(void)
{
	self.tele_lo = Read_Coords();
	self.tele_hi = Read_Coords();
	self.push_vel = Read_Floats();
	self.is_push = TRUE;
	has_push = TRUE;
	push_clear_gap = 0;
}

// A command has left the replayed player where they are. What pushes them
// there sets their velocity, as trigger_push_touch() does on the server.
float Push_Take(entity e)
{
	if (!has_push)
		return FALSE;

	entity t = Teleport_At(is_push, e.origin, 0);

	if (!t)
		return FALSE;

	e.velocity = t.push_vel;
	return TRUE;
}

/*
 * A replay that moved the player is over. A teleporter the view was turned
 * for, that neither the server's count nor this replay has taken them through,
 * was not gone through after all: the next one is counted from where the
 * replay stands.
 */
void Teleport_ReplayEnd(void)
{
	if (!Teleport_Ahead(turned, replay_count))
		return;

	vector angles = getproperty(VF_CL_VIEWANGLES);
	float remaining = 16;
	while (turned != replay_count && remaining > 0)
	{
		angles += turn_delta[turned & 15];
		turned = (turned - 1) & 255;
		remaining = remaining - 1;
	}
	turned = replay_count;

	Teleport_Turn(angles);
}

// A forced angle belongs to the server, even if the last replay ended in death.
void Teleport_ForgetTurn(void)
{
	turned = server_turns;
	turn_fresh = FALSE;
}

// After the view is made: see turn_fresh.
void Teleport_ApplyView(void)
{
	if (!turn_fresh)
		return;

	turn_fresh = FALSE;
	setproperty(VF_ANGLES, turn_angles);
}

// The server's flash for a teleport. Returns true for one that was shown here.
float Teleport_ServerFog(vector org)
{
	if (echo_until <= cltime)
		return FALSE;

	if (echo_fog_from && vlen(org - echo_from) < TELEPORT_ECHO_NEAR)
	{
		echo_fog_from = FALSE;
		return TRUE;
	}

	if (echo_fog_exit && vlen(org - echo_fog) < TELEPORT_ECHO_NEAR)
	{
		echo_fog_exit = FALSE;
		return TRUE;
	}

	return FALSE;
}

/*
 * A sound from the server. Returns true for one of a teleport that was heard
 * here: at the exit it comes from the player, and where they went in from a
 * stand-in the server leaves there.
 */
float Teleport_ServerSound(float entnum, string soundname, vector org)
{
	if (echo_until <= cltime)
		return FALSE;

	if (substring(soundname, 0, 11) != "misc/r_tele")
		return FALSE;

	if (entnum == player_localentnum)
	{
		if (!echo_sound_exit)
			return FALSE;

		echo_sound_exit = FALSE;
		return TRUE;
	}

	if (echo_sound_from && vlen(org - echo_from) < TELEPORT_ECHO_NEAR)
	{
		echo_sound_from = FALSE;
		return TRUE;
	}

	return FALSE;
}
