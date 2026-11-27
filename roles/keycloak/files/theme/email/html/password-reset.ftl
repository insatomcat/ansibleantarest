<#--
  Keycloak's own mail for "Forgot Password?" (theme/base/email/html/
  password-reset.ftl of 26.8), plus the username and the address of
  Antares-Web, for the reasons given in executeActions.ftl.

  Deployed by the playbook (roles/keycloak/tasks/theme.yml); edit it there.
-->
<#outputformat "plainText">
<#assign antaresAppUrl = properties.antaresAppUrl>
<#if !antaresAppUrl?matches("https?://.*")><#assign antaresAppUrl = link?keep_before(properties.antaresKeycloakPath + "/realms/") + antaresAppUrl></#if>
</#outputformat>
<#import "template.ftl" as layout>
<@layout.emailLayout>
${kcSanitize(msg("passwordResetBodyHtml",link, linkExpiration, realmName, linkExpirationFormatter(linkExpiration), user.username, antaresAppUrl))?no_esc}
</@layout.emailLayout>
