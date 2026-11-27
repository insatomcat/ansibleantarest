<#ftl output_format="plainText">
<#--
  The text part of html/password-reset.ftl: Keycloak's own, plus the
  username and the address of Antares-Web.
-->
<#assign antaresAppUrl = properties.antaresAppUrl>
<#if !antaresAppUrl?matches("https?://.*")><#assign antaresAppUrl = link?keep_before(properties.antaresKeycloakPath + "/realms/") + antaresAppUrl></#if>
${msg("passwordResetBody",link, linkExpiration, realmName, linkExpirationFormatter(linkExpiration), user.username, antaresAppUrl)}
