# discourse-gated-themes

A Discourse plugin that restricts color schemes to specific user groups. Useful for offering premium/exclusive visual themes to paid members, patrons, or any group-based tier.

## How It Works

Discourse lets admins create multiple color schemes and mark them as "user selectable." By default, **all** user-selectable schemes appear in every user's Interface preferences. This plugin adds group-based filtering with three layers of enforcement:

1. **Frontend filtering** — The color scheme picker only shows schemes the user is authorized to see. Unauthorized schemes are excluded from the serialized site data entirely (not just hidden with CSS).

2. **Backend validation** — Even if a user crafts a direct API request with a premium scheme ID, the plugin intercepts `UserUpdater#update` and strips the unauthorized scheme before it's saved. Blocked attempts are logged.

3. **Automatic downgrade** — When a user is removed from a premium group (subscription expires, manual removal, etc.), the plugin automatically resets their color scheme to the site default if they were using a gated scheme. No stale premium visuals.

## Installation

Add the plugin's repository URL to your `app.yml`:

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/AskTechEnclave/discourse-gated-themes.git
```

Rebuild the container:

```bash
./launcher rebuild app
```

## Configuration

After installation, go to **Admin → Settings** and search for `gated themes`.

| Setting | Description | Default |
|---------|-------------|---------|
| `gated_themes_enabled` | Master switch for the plugin. | `true` |
| `gated_themes_allowed_groups` | Groups that can access **all** color schemes. Users outside these groups only see the "free" schemes. | (empty) |
| `gated_themes_free_scheme_prefix` | Schemes whose name starts with this prefix are visible to everyone. All other schemes are gated. | (empty) |

**The plugin does nothing until both settings are configured.** With an empty prefix or no groups selected, all schemes remain visible to all users.

### Example Setup

Suppose you have these color schemes:
- MyForum Light
- MyForum Dark
- Cyberpunk
- Neon
- Midnight

And a group called `premium_members`.

Set:
- `gated_themes_allowed_groups` → `premium_members`
- `gated_themes_free_scheme_prefix` → `MyForum`

**Result:**
- All users see: MyForum Light, MyForum Dark
- `premium_members` see: all 5 schemes
- Admins always see all schemes regardless
- When a user leaves `premium_members` while using "Cyberpunk", their scheme auto-resets to the site default

## How Gating Is Enforced

| Layer | What it does | Bypass protection |
|-------|-------------|-------------------|
| **SiteSerializer override** | Filters `user_color_schemes` before sending to the frontend. The scheme picker never shows gated schemes to unauthorized users. | Prevents casual access — schemes don't appear in the UI. |
| **UserUpdater prepend** | Intercepts preference saves and strips unauthorized `color_scheme_id` / `dark_scheme_id` from the attributes hash. | Prevents API-level bypass via `PUT /u/username.json` with a gated scheme ID. |
| **Group removal listener** | Listens to `:user_removed_from_group` events. When a user loses access to a premium group, resets their scheme if it's no longer accessible. | Handles subscription expiry, manual removal, and automated group changes. |

## Serializer Extensions

The plugin extends Discourse's serializers so the frontend (or other plugins) can react to gating:

### CurrentUser

```json
{
  "current_user": {
    "has_premium_themes": true
  }
}
```

`has_premium_themes` is `true` if the user is in an allowed group or is an admin. Use this to show upgrade prompts or "Premium" badges in custom theme components.

### ColorSchemeSelectable

Each color scheme in the picker includes:

```json
{
  "id": 5,
  "name": "Cyberpunk",
  "is_gated": true
}
```

`is_gated` is `true` for schemes that don't match the free prefix. Use this in custom theme components to render a lock icon or "Premium" label next to gated schemes (for users who can see them).

## Helper Methods

The plugin adds a helper method to the User model:

```ruby
user.has_premium_themes?
# => true if user is admin or in an allowed group
```

Other plugins can use this for conditional logic without depending on the module directly.

## Scheme Naming Convention

The plugin uses a **name prefix** to distinguish free from gated schemes. This is intentionally simple:

- Name your free schemes with a common prefix (e.g., `MyForum Light`, `MyForum Dark`)
- Name your premium schemes with different prefixes (e.g., `Cyberpunk`, `Neon`, `Midnight`)
- Set the free prefix to `MyForum`
- Any scheme not starting with `MyForum` becomes gated

This avoids database migrations or join tables — it works purely with scheme names and site settings.

## Multiple Groups

The `gated_themes_allowed_groups` setting accepts multiple groups. A user in **any** of the listed groups gets access to all schemes. This supports tiered setups:

- `silver_members` → access to all schemes
- `gold_members` → access to all schemes
- Free users → only see schemes matching the prefix

If you need different schemes for different tiers (silver sees 3 premium, gold sees all 5), that would require a more complex per-scheme-to-group mapping which is beyond this plugin's scope.

## Compatibility

- Requires Discourse 2.7.0 or later
- Works with any theme that defines color schemes in `about.json`
- Does not modify Discourse core — uses `reloadable_patch`, `prepend`, `add_to_class`, and `add_to_serializer`
- Caching: the global `user_color_schemes` cache is preserved; filtering happens post-cache per request
- Listens to `:user_removed_from_group` event for automatic cleanup

## License

MIT
