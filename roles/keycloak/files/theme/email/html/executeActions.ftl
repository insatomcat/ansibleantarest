<#--
  Keycloak's own mail for the actions an administrator sends from the console
  (theme/base/email/html/executeActions.ftl of 26.8), with two more arguments
  to its message: the username of the account and the address of Antares-Web.

  Antares-Web logs people in with the username alone, and a member who has
  just been sent this mail knows their e-mail address and nothing else. The
  mail is where they look first, so it says the username and where to use it.
  The wording is in ../messages/messages_en.properties.

  Antares-Web is served at the root of the name Keycloak lives under, and the
  link of this mail is built on that name: the address of Antares-Web is the
  part of the link before Keycloak's own path, unless antaresAppUrl is a full
  URL already (theme.properties).

  Deployed by the playbook (roles/keycloak/tasks/theme.yml); edit it there.
-->
<#outputformat "plainText">
<#assign requiredActionsText><#if requiredActions??><#list requiredActions><#items as reqActionItem>${msg("requiredAction.${reqActionItem}")}<#sep>, </#sep></#items></#list></#if></#assign>
<#assign antaresAppUrl = properties.antaresAppUrl>
<#if !antaresAppUrl?matches("https?://.*")><#assign antaresAppUrl = link?keep_before(properties.antaresKeycloakPath + "/realms/") + antaresAppUrl></#if>
</#outputformat>

<#import "template.ftl" as layout>
<@layout.emailLayout>
${kcSanitize(msg("executeActionsBodyHtml",link, linkExpiration, realmName, requiredActionsText, linkExpirationFormatter(linkExpiration), user.username, antaresAppUrl))?no_esc}
</@layout.emailLayout>
