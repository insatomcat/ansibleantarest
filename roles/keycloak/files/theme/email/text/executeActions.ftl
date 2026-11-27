<#ftl output_format="plainText">
<#--
  The text part of html/executeActions.ftl: Keycloak's own
  (theme/base/email/text/executeActions.ftl of 26.8), plus the username and
  the address of Antares-Web. Why, in html/executeActions.ftl.
-->
<#assign requiredActionsText><#if requiredActions??><#list requiredActions><#items as reqActionItem>${msg("requiredAction.${reqActionItem}")}<#sep>, </#items></#list><#else></#if></#assign>
<#assign antaresAppUrl = properties.antaresAppUrl>
<#if !antaresAppUrl?matches("https?://.*")><#assign antaresAppUrl = link?keep_before(properties.antaresKeycloakPath + "/realms/") + antaresAppUrl></#if>

${msg("executeActionsBody",link, linkExpiration, realmName, requiredActionsText, linkExpirationFormatter(linkExpiration), user.username, antaresAppUrl)}
