/*
 * Predicted weapon sounds, and suppression of the server's echo of them. The
 * player's own jump and landing go the same way; see move_sounds.qc.
 *
 * A predicted shot plays its sound at once, and the server's copy of it, a
 * round trip later, has to be dropped. Firing pushes a one-shot token, and the
 * first matching server sound consumes it, so a sound that was not predicted
 * still reaches the player. Tokens expire, so that a prediction the server
 * never confirms cannot silence a later sound.
 */

typedef struct
{
	string	sample;
	float	chan;
	float	expires;	// a token is live while this is still ahead of cltime
} token_t;

static token_t tokens[MAX_SOUND_TOKENS];

void Sound_Reset(void)
{
	// Expiring a token is all it takes to retire it; nothing reads the rest.
	for (float i = 0; i < tokens.length; i++)
		tokens[i].expires = 0;
}

static void Sound_PushToken(string sample, float chan)
{
	float oldest = 0;

	for (float i = 0; i < tokens.length; i++)
	{
		if (tokens[i].expires <= cltime)
		{
			oldest = i;
			break;
		}

		// All slots live: overwrite whichever expires first.
		if (tokens[i].expires < tokens[oldest].expires)
			oldest = i;
	}

	tokens[oldest].sample = sample;
	tokens[oldest].chan = chan;
	tokens[oldest].expires = cltime + SOUND_TOKEN_TTL;
}

// Play a sound we are predicting, and arrange for the server's copy to be
// dropped when it arrives.
void Sound_PlayPredicted(string sample, float chan)
{
	if (sample == "")
		return;

	if (!autocvar_cl_predict_weaponsound)
		return;

	Sound_PushToken(sample, chan);

	// ATTN_NONE: this is our own weapon, it should not fall off with distance.
	sound(viewweapon, chan, sample, 1, ATTN_NONE);
}

// The same for a sound that comes from a place in the world.
void Sound_PlayPredictedAt(string sample, float chan, vector org)
{
	if (!autocvar_cl_predict_weaponsound)
		return;

	Sound_PushToken(sample, chan);
	pointsound(org, sample, 1, ATTN_NORM);
}

// The same for a sound the player makes themselves, which the weapon's setting
// does not rule.
void Sound_PlayPredictedOwn(string sample, float chan)
{
	Sound_PushToken(sample, chan);
	sound(viewweapon, chan, sample, 1, ATTN_NONE);
}

/*
 * The same for a sound of one of the weapons, which the player may have left
 * to the server: cl_predict_weaponsound predicts all of them at 1, and at any
 * other value but 0 all but those of the weapons whose bits it has set. That
 * is what it did in Reki's ezQuake fork.
 */
void Sound_PlayPredictedWeapon(string sample, float chan, float widx)
{
	if (autocvar_cl_predict_weaponsound & Weapon_SoundBit(widx))
		return;

	Sound_PlayPredicted(sample, chan);
}

/*
 * Take the token matching a sound the server is about to play, if we hold one.
 * Returns true when the caller should drop that sound as our own echo.
 */
float Sound_Consume(string soundname, float channel)
{
	for (float i = 0; i < tokens.length; i++)
	{
		if (tokens[i].expires <= cltime)
			continue;
		if (tokens[i].sample != soundname)
			continue;

		// A token on CHAN_AUTO was played on a channel of the engine's choosing,
		// so accept the sound whatever channel it arrives on.
		if (tokens[i].chan != channel && tokens[i].chan != CHAN_AUTO)
			continue;

		/*
		 * The lightning gun's comes round again for as long as it fires, and the
		 * server and we each time it by a clock of our own: every 0.6 s here is
		 * at times 0.7 s there. So they do not go one to one, and one of ours
		 * stands for all of the server's until it is forgotten.
		 */
		if (soundname != "weapons/lhit.wav")
			tokens[i].expires = 0;

		return TRUE;
	}

	return FALSE;
}

// Whether the server's copy of a predicted sound is still to come on this channel.
float Sound_Awaited(float channel)
{
	for (float i = 0; i < tokens.length; i++)
	{
		if (tokens[i].expires > cltime && tokens[i].chan == channel)
			return TRUE;
	}

	return FALSE;
}
