# frozen_string_literal: true

# name: discourse-gated-themes
# about: Restrict color schemes to specific user groups. Free users see a configurable subset; premium groups see all schemes.
# meta_topic_id: TODO
# version: 1.0.0
# authors: TechEnclave
# url: https://github.com/AskTechEnclave/discourse-gated-themes
# required_version: 2.7.0

enabled_site_setting :gated_themes_enabled

module ::DiscourseGatedThemes
  PLUGIN_NAME = "discourse-gated-themes"

  def self.enabled?
    SiteSetting.gated_themes_enabled
  end

  def self.allowed_group_ids
    ids = SiteSetting.gated_themes_allowed_groups.to_s
    return [] if ids.blank?
    ids.split("|").map(&:to_i).reject(&:zero?)
  end

  def self.free_scheme_prefix
    SiteSetting.gated_themes_free_scheme_prefix.presence || ""
  end

  def self.scheme_allowed_for_user?(scheme, user)
    return true unless enabled?
    return true if free_scheme?(scheme)
    return false if user.blank?
    return true if user.admin?

    group_ids = allowed_group_ids
    return true if group_ids.empty?

    user.in_any_groups?(group_ids)
  end

  def self.free_scheme?(scheme)
    prefix = free_scheme_prefix
    return true if prefix.blank?

    scheme.name.start_with?(prefix)
  end
end

after_initialize do
  # Layer 1: Filter color schemes in the site serializer.
  #
  # The default SiteSerializer#user_color_schemes caches all user-selectable
  # schemes globally. We keep that cache but filter the result per-user so
  # ungated users only see schemes matching the free prefix.
  reloadable_patch do |plugin|
    SiteSerializer.class_eval do
      define_method(:user_color_schemes) do
        all_schemes =
          cache_fragment("user_color_schemes") do
            schemes =
              ColorScheme
                .includes(:color_scheme_colors)
                .where("user_selectable")
                .order(:name)
            ActiveModel::ArraySerializer.new(
              schemes,
              each_serializer: ColorSchemeSelectableSerializer,
            ).as_json
          end

        return all_schemes unless DiscourseGatedThemes.enabled?

        user = scope&.user

        # Staff and allowed-group users see everything
        if user&.admin? ||
             (user && DiscourseGatedThemes.allowed_group_ids.present? &&
               user.in_any_groups?(DiscourseGatedThemes.allowed_group_ids))
          return all_schemes
        end

        # Other users only see schemes matching the free prefix
        prefix = DiscourseGatedThemes.free_scheme_prefix
        return all_schemes if prefix.blank?

        all_schemes.select { |s| s["name"]&.start_with?(prefix) || s[:name]&.start_with?(prefix) }
      end
    end
  end

  # Layer 2: Validate color_scheme_id and dark_scheme_id on preference save.
  #
  # Intercepts UserUpdater#update to strip unauthorized scheme IDs from the
  # attributes hash before they reach the OPTION_ATTR loop. This prevents
  # API-level bypass via direct PUT requests.
  reloadable_patch do |plugin|
    UserUpdater.prepend(
      Module.new do
        def update(attributes = {})
          if DiscourseGatedThemes.enabled?
            %i[color_scheme_id dark_scheme_id].each do |attr|
              next unless attributes.key?(attr)

              scheme_id = attributes[attr]
              next if scheme_id.blank?

              scheme = ColorScheme.find_by(id: scheme_id)
              next if scheme.nil?

              unless DiscourseGatedThemes.scheme_allowed_for_user?(scheme, user)
                attributes.delete(attr)
                Rails.logger.warn(
                  "[DiscourseGatedThemes] Blocked user #{user.id} from setting #{attr}=#{scheme_id} (#{scheme.name})",
                )
              end
            end
          end

          super(attributes)
        end
      end,
    )
  end
end
