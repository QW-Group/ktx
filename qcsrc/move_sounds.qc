/*
 * The sounds the player makes as they move, which the replay predicts: a jump
 * from the ground, a landing from a fall, their feet going into water, slime
 * or lava and coming out, and the wind of a push. PlayerJump, CheckLand,
 * WaterMove and trigger_push_touch are the server's side of them, and each is
 * asked for here as it is there.
 *
 * A sound is played as the replay first comes to the command it happens in,
 * and the server's copy of it, a round trip later, is dropped; see
 * weapon_sounds.qc. That copy would also have taken its channel from whatever
 * the player was making there: a landing that hurts is sent right after the
 * pain it causes, which no client gets to play. So while a copy is still to
 * come, what the server has the player make on its channel is played here, on
 * an entity of our own, where the copy cuts it as it arrives.
 */

const float		LAND_SPEED		= -300;	// a landing from a fall faster than this is heard
const float		WIND_AGAIN		= 1.5;	// how long it is until the wind of a push is heard again

static float	wind_next;		// when that is
static entity	own_voice;		// plays the player's sounds while a copy is awaited

void MoveSound_Init(void)
{
	precache_sound("player/plyrjmp8.wav");
	precache_sound("player/land.wav");
	precache_sound("player/land2.wav");
	precache_sound("player/h2ojump.wav");
	precache_sound("player/inh2o.wav");
	precache_sound("player/slimbrn2.wav");
	precache_sound("player/inlava.wav");
	precache_sound("misc/outwater.wav");
	precache_sound("ambience/windfly.wav");
	precache_sound("misc/null.wav");

	own_voice = spawn();
}

// How fast a fall has to be for its landing to hurt; see Customize_Maps.
static float MoveSound_HurtSpeed(void)
{
	return (serverkey("map") == "q1dm17") ? -1000 : -650;
}

// The player has jumped from the ground.
void MoveSound_Jump(void)
{
	if (autocvar_cl_predict_sound)
		Sound_PlayPredictedOwn("player/plyrjmp8.wav", CHAN_BODY);
}

// What the player's feet are in has changed to this: they have gone into
// water, slime or lava, or come out.
void MoveSound_Water(float feet)
{
	if (!autocvar_cl_predict_sound)
		return;

	if (feet > CONTENT_WATER)
		Sound_PlayPredictedOwn("misc/outwater.wav", CHAN_BODY);
	else if (feet == CONTENT_WATER)
		Sound_PlayPredictedOwn("player/inh2o.wav", CHAN_BODY);
	else if (feet == CONTENT_SLIME)
		Sound_PlayPredictedOwn("player/slimbrn2.wav", CHAN_BODY);
	else if (feet == CONTENT_LAVA)
		Sound_PlayPredictedOwn("player/inlava.wav", CHAN_BODY);
}

// The player has landed with their feet in this, having gone upwards at this speed.
void MoveSound_Land(float speed, float feet)
{
	if (!autocvar_cl_predict_sound)
		return;

	if (feet == CONTENT_WATER)
		Sound_PlayPredictedOwn("player/h2ojump.wav", CHAN_BODY);
	else if (speed < MoveSound_HurtSpeed())
		Sound_PlayPredictedOwn("player/land2.wav", CHAN_VOICE);
	else
		Sound_PlayPredictedOwn("player/land.wav", CHAN_VOICE);
}

// Something pushes the player, as a jump pad does.
void MoveSound_Push(void)
{
	if (cltime < wind_next)
		return;

	wind_next = cltime + WIND_AGAIN;

	if (autocvar_cl_predict_sound)
		Sound_PlayPredictedOwn("ambience/windfly.wav", CHAN_AUTO);
}

/*
 * The server is about to play a sound. Returns true for one the engine is not
 * to play: the copy of a sound of ours, or one that is played here because
 * such a copy is still to come on its channel.
 */
float MoveSound_Server(float entnum, float channel, string sample, float vol)
{
	if (entnum != player_localentnum)
		return FALSE;

	if (sample == "ambience/windfly.wav")
		return Sound_Consume(sample, channel);

	if (channel != CHAN_VOICE && channel != CHAN_BODY)
		return FALSE;

	if (Sound_Consume(sample, channel))
	{
		sound(own_voice, channel, "misc/null.wav", 1, ATTN_NONE);
		return TRUE;
	}

	if (!Sound_Awaited(channel))
		return FALSE;

	sound(own_voice, channel, sample, vol, ATTN_NONE);
	return TRUE;
}
