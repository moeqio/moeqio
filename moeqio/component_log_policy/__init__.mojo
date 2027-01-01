"""Component log policy: ComponentLevelPolicy."""


@fieldwise_init
struct ComponentLevelPolicy(Movable):
    """One explicit component override; all other names inherit the default."""

    var default_minimum: String
    """Default minimum for ComponentLevelPolicy."""
    var component: String
    """Component for ComponentLevelPolicy."""
    var override_minimum: String
    """Override minimum for ComponentLevelPolicy."""

    def resolve(self, name: String) -> String:
        """Resolve for ComponentLevelPolicy.

        Args:
            name: Name (String).

        Returns:
            The String result of `resolve`.
        """
        if name == self.component:
            return self.override_minimum.copy()
        return self.default_minimum.copy()
