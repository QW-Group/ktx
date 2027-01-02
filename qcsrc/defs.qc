/*
 * Client-side prediction for KTX's own antilag, sv_antilag 1.
 *
 * The server sends each player, and them alone, the state it left them in
 * after the last of their commands it ran. On every view frame the commands it
 * has not acknowledged yet are replayed on top of that, so what the player does
 * shows as they do it rather than a round trip later. The file of each module
 * says what it predicts.
 *
 * Three clocks are in play and must not be conflated:
 *   client_time  the server's per-player weapon clock, which only that
 *                player's commands move on; here it is advanced by replaying
 *                usercmd durations. Drives the weapon state machine.
 *   time         interpolated server time. Drives projectile flight and the
 *                extrapolation of server-sent projectiles.
 *   cltime       real client time, which never stops. Drives everything the
 *                player sees directly: trail spacing, the view model blend,
 *                grenade spin and the beam.
 */

// ==========================================================================
// Wire protocol, mirrors ktx include/progs.h and include/g_consts.h
//
// The sendflag sets are bit lists, so they are written as such: each entry is
// the next bit up, in the order the server writes the fields.
// ==========================================================================

const float ENT_WEAPONINFO	= 1;
const float ENT_PROJECTILE	= 2;
const float ENT_HOOKINFO	= 3;
const float ENT_MOVEINFO	= 4;
const float ENT_MOVER		= 5;
const float ENT_TELEPORT	= 6;
const float ENT_PUSH		= 7;

// weapon state: one byte carries the respawn generation above the weapon index
const float WEAPONINFO_WEAPON_MASK		= 0x0f;
const float WEAPONINFO_GENERATION_SHIFT	= 4;
// and one the next weapon above the scheduled state
const float WEAPONINFO_THINK_MASK		= 0x0f;
const float WEAPONINFO_NEXT_SHIFT		= 4;

// projectile payload
enumflags
{
	PROJECTILE_ORIGIN,
	PROJECTILE_MODEL,
	PROJECTILE_ANGLES,
	PROJECTILE_OWNER,
	PROJECTILE_SPAWN_ORIGIN,
	PROJECTILE_HOOK,	// a grappling hook; a mark with nothing sent for it
	PROJECTILE_CLOCKS	// to its owner: when it was fired on their clock, and when it explodes
};

// the state of the player's own grappling hook
enumflags
{
	HOOKINFO_OUT,		// thrown and not yet back
	HOOKINFO_ON,		// anchored, and pulling the player
	HOOKINFO_HIDDEN,	// in a player, where it is not drawn
	HOOKINFO_CUSTOM,	// the server uses the star and chain models
	HOOKINFO_NOPREDICT	// the haste rune changes its speeds
};

// how the player moves
enumflags
{
	MOVEINFO_ONGROUND,
	MOVEINFO_JUMPHELD,	// the engine's jump_held: a jump has started and is still held
	MOVEINFO_SCALE		// kick_scale follows; it is 1 when it does not
};

// how many of the player's own splashes are pending rides above the flags
const float MOVEINFO_SPLASH_SHIFT	= 3;
const float MOVEINFO_SPLASH_MASK	= 3;
// ... and above that: the server does not move them as it does one who walks
const float MOVEINFO_NOWALK			= 32;
// a teleporter does not take them as it is told of here; see teleport.qc
const float MOVEINFO_NOTELEPORT		= 64;
// they stand on a mover handed to us; its number and where it was follow
const float MOVEINFO_RIDE			= 128;

// a plat, a door or a train the server has handed to us
enumflags
{
	MOVER_MODEL,
	MOVER_MOVE		// where it is, where it is going, and when it gets there
};

/*
 * Effect bits as the server sends them with a projectile. These are
 * QuakeWorld's numbers, which are not the engine's EF_* in every case: green is
 * 2 here, and bits 16 and 32 mean something else to the engine. So they are
 * kept apart from the entity's own .effects.
 */
const float SVEF_GREEN			= 2;
const float SVEF_BRIGHTLIGHT	= 4;
const float SVEF_DIMLIGHT		= 8;
const float SVEF_BLUE			= 64;
const float SVEF_RED			= 128;

// server prediction flags
enumflags
{
	PRDFL_MIDAIR,
	PRDFL_COILGUN,
	PRDFL_YAWNMODE,
	PRDFL_NOGRENADES,	// all fired, where they are counted apart from the rockets
	PRDFL_DISCHARGE,	// the lightning gun lets all of its cells go at once under water
	PRDFL_HOLDFIRE,		// nobody fires yet, though they may change weapons
	PRDFL_AUTO_LG		// the default order prefers the lightning gun outside deep water
};

// Not a flag: the server sends this as the whole byte to disable prediction.
const float PRDFL_FORCEOFF	= 255;

// item bits, for the weapon a switch is allowed to select
enumflags
{
	IT_SHOTGUN,
	IT_SUPER_SHOTGUN,
	IT_NAILGUN,
	IT_SUPER_NAILGUN,
	IT_GRENADE_LAUNCHER,
	IT_ROCKET_LAUNCHER,
	IT_LIGHTNING,
	IT_AXE			= 4096,
	IT_INVISIBILITY	= 524288,
	IT_INVULNERABILITY	= 1048576,
	IT_SUIT			= 2097152,
	IT_QUAD			= 4194304,
	IT_HOOK			= 8388608
};

/*
 * Stats the mod publishes. The engine reserves 0..31 for itself and hands mods
 * 32..127; keep these in step with include/g_local.h.
 *
 * Gravity comes this way because no builtin gives the csprogs the movevars
 * the client was sent.
 */
const float STAT_KTX_GRAVITY	= 32;
const float DEFAULT_GRAVITY		= 800;

// the usercmd buttons the prediction reads
const float BUTTON_ATTACK	= 1;
const float BUTTON_JUMP		= 2;

const float IMPULSE_CYCLE		= 10;	// the next weapon
const float IMPULSE_CYCLE_BACK	= 12;	// the previous one
const float IMPULSE_HOOK		= 22;
// runstandardplayerphysics keeps what is left of a jump out of water here, as the
// server's engine does
.float teleport_time;

// runstandardplayerphysics keeps the engine's jump_held in this .pmove_flags bit
const float PMF_JUMP_HELD	= 1;

/*
 * A dimension_hit with the low bit cleared, which is the bit the engine gives
 * network entities. Traces from an entity carrying this leave those out: they
 * see the world, and the solid entities of our own, the plats, doors and
 * trains of mover.qc.
 */
const float TRACE_SKIP_NETWORK	= 254;

// ==========================================================================
// Weapon definition flags
//
// Set on the animation states in weapon_table.qc.
// ==========================================================================

enumflags
{
	ANIM_SOUND,			// play .sound on entering this state
	ANIM_PROJECTILE,	// spawn a predicted projectile on entering
	ANIM_LGBEAM,		// draw the predicted lightning beam
	ANIM_DEFAULT,		// the idle state; where a finished animation lands
	ANIM_ATTACK,		// firing state: sets attack_finished
	ANIM_BRANCH,		// re-tests +attack on entry, exits to .alt
	ANIM_SOUNDAUTO,		// .sound goes on CHAN_AUTO instead of CHAN_WEAPON
	ANIM_LTIME,			// throttled by the lightning sound window
	ANIM_SOUND2			// a second sound, always on CHAN_WEAPON
};

// ==========================================================================
// Tunables
// ==========================================================================

const float PRED_BACKUP			= 64;	// input frame ring, matches UPDATE_BACKUP
const float PRED_MASK			= 63;

const float LG_SOUND_WINDOW		= 0.6;	// lightning re-triggers its sound this often
const float LG_ATTACK_TIME		= 0.2;	// lightning refire, overrides the table
const float RESPAWN_GUARD		= 0.05;	// server discards attacks and jumps this long after spawning
const float WATERJUMP_SPEED		= 310;	// how fast a jump out of water sends the player up, which nothing else does
const float WATERJUMP_TIME		= 2;		// ... and how long it lasts at most
const float ATTACK_HOLDOFF		= 0.05;	// and holds the weapon shut this long while it cannot fire
const float SHOT_SAME_WINDOW	= 0.05;	// shots closer than this on the weapon clock are the same shot
const float NEWMIS_STEP			= 0.05;	// the server advances a new missile one frame
const float SERVER_FRAME		= 0.013;	// how long a server frame is, where nothing says
const float SERVER_FRAME_MAX	= 0.1;	// ... and the longest one the server runs, by default

const float HANDOFF_GRENADE_DIST	= 128;	// grenade may be adopted within this
const float HANDOFF_DIST			= 64;	// other projectiles, generous case
const float HANDOFF_PERP			= 8;	// ... or this far off the flight line
const float HANDOFF_PHASE			= 256;	// ... and this far along it
const float HANDOFF_MIN_TIME		= 0.15;
const float HANDOFF_MAX_TIME		= 0.3;
const float HANDOFF_EASE_FACTOR		= 6;	// ... easing this much of the gap per second

const float TRAIL_PERIOD		= 0.013;	// spacing between trail emissions
const float TRAIL_SEED_TIME		= 0.4;	// trust a muzzle position no more flight than this back
const float TRAIL_PIECE_MAX		= 96;	// a trail is laid in pieces no longer than this
const float TRAIL_OWN_START	= 120;	// our own projectile trails from this far out
const vector GRENADE_SPIN		= '300 300 300';
const float SPIN_STEP_MAX		= 0.05;	// cap one frame's worth of tumble
const float TOO_CLOSE_RADIUS	= 8;	// hide our own projectile inside this
const float BOUNCE_FACTOR		= 0.5;	// grenade restitution
const float BOUNCE_MAX_BUMPS	= 5;

const float IMPACT_LOOKAHEAD	= 0.02;	// sweep this far past the present position
const float LOCAL_MIN_LIFETIME	= 0.05;	// a prediction lasts at least this long

// FTE's default r_rocketlight_colour, for where that cvar cannot be read
const float ROCKET_LIGHT_RADIUS	= 200;
const vector ROCKET_LIGHT_COLOUR	= '2 1 0.25';

// Lights for the effect bits on a projectile, see Projectile_EffectLight.
const float EFFECT_LIGHT_RADIUS		= 200;
const float EFFECT_BRIGHT_RADIUS	= 400;	// SVEF_BRIGHTLIGHT
const vector EFFECT_LIGHT_PLAIN		= '0.4 0.2 0.1';	// bright or dim, no tint
const vector EFFECT_LIGHT_RED		= '0.6 0.1 0.1';
const vector EFFECT_LIGHT_GREEN		= '0.1 0.6 0.1';
const vector EFFECT_LIGHT_BLUE		= '0.1 0.1 0.6';

const float SOUND_TOKEN_TTL		= 1.0;	// unmatched suppression tokens expire
const float MAX_SOUND_TOKENS	= 8;

const float VIEWMODEL_BLEND_RATE	= 10;	// view model pose blend, per second

// A grappling hook as it is drawn; how it flies and pulls is in hook.qc.
const float HOOK_CHAIN_MIN		= 100;	// no chain on an anchored hook nearer than this
const vector HOOK_SPIN			= '-250 -250 -250';

const float BEAM_RANGE			= 600;
const float BEAM_HOLD			= 0.2;	// keep re-issuing a predicted beam this long, as the engine does the server's
const float BEAM_LATE			= 0.1;	// ... and this much longer while the trigger is held
const float BEAM_ECHO			= 0.5;	// the server's beam for a shot of ours comes within this
const float BEAM_SERVER_HOLD	= 0.15;	// treat the server's beam as live this long after one arrives

// ==========================================================================
// Builtins the generated fteextensions.qc leaves out
// ==========================================================================

/*
 * Works the view out as the engine does for its own player, from e's origin,
 * velocity and FL_ONGROUND: the smoothing of steps, the view height, the bob
 * and the kick. It also resets the view properties as clearscene does, with
 * the sbar and the crosshair off, so those are set after it. FTE ignores flags.
 */
void(entity e, float flags) V_CalcRefdef = #640;

// ==========================================================================
// Reading
//
// A vector as the server wrote it. A vector constructor evaluates its
// components left to right, so these read the three in the order they were
// written.
// ==========================================================================

vector Read_Coords(void)
{
	return [readcoord(), readcoord(), readcoord()];
}

vector Read_Floats(void)
{
	return [readfloat(), readfloat(), readfloat()];
}

// ==========================================================================
// Cvars
//
// Named to match ezQuake so a player's existing settings carry over. They
// choose among what is predicted where the server runs its antilag; where it
// does not, nothing is, whatever they say.
// ==========================================================================

var float autocvar_cl_nopred_weapon			= 0;
// 0 leaves the weapons' sounds to the server and 1 predicts them. Any other
// value predicts all but those of the weapons whose bits it has set: 2 the axe,
// 4 the shotgun, and so on by the weapon's number to 256 for the lightning gun
var float autocvar_cl_predict_weaponsound	= 1;
var float autocvar_cl_predict_projectiles	= 1;
var float autocvar_cl_predict_beam			= 1;
// 0 shows the grappling hook and its pull as the server sends them
var float autocvar_cl_predict_hook			= 1;
// 0 leaves the kick of the player's own rockets and grenades, and the
// explosion that goes with it, to the server
var float autocvar_cl_predict_knockback		= 1;
// 0 takes the player through a teleporter when the server's word of it arrives
var float autocvar_cl_predict_teleport		= 1;
// 0 shows at once what the server's word on the player moves them by; from 0.1
// to 2 it is drawn off over a few frames, more slowly the higher
var float autocvar_cl_predict_smoothview	= 1;
// 0 leaves the sounds of the player's own jump and landing to the server
var float autocvar_cl_predict_sound			= 1;
var float autocvar_cl_predict_buffer		= 1;
// 0 off, 1 the events worth noticing, 2 adds per-frame traces
var float autocvar_cl_predict_debug			= 0;
// ezQuake's setting to draw rockets with the grenade's model
var float autocvar_cl_r2g					= 0;

// ==========================================================================
// Shared state
//
// Everything else each module keeps to itself; the files are listed in
// progs.src in dependency order, so nothing here needs declaring ahead.
// ==========================================================================

entity	viewweapon;	// the entity carrying our predicted view model
float	engine_is_ezquake;	// it differs from FTE in places; see where this is read
float	sv_gravity;	// the server's, which csqc cannot otherwise see

// how far from where the engine has the player the replay draws them; see move.qc
vector	move_view_shift;

/*
 * The player's own grappling hook, for the modules that are listed before the
 * one that predicts it.
 */
float	hook_predicting;	// it is drawn from the prediction this frame
float	hook_custom_models;	// the server uses the star and chain models
float	hook_own_entnum;	// the server's entity for it, or 0

// The server has told us something since the last replay; see WeaponState_ReplayStands.
float replay_news;
