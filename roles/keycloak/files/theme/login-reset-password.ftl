<#--
  Keycloak's own "Forgot Password?" page (theme/keycloak.v2/login/
  login-reset-password.ftl of 26.8), with its "Back to Login" link pointed at
  Antares-Web.

  A member reaches this page from the "Forgot password?" link under the login
  form of Antares-Web, which names the account-console client because
  Antares-Web is not a client of the realm. Keycloak's link goes back to the
  login page of that client, a Keycloak login form the member has never seen,
  while the login they were on is the one of Antares-Web. Without
  antaresAppUrl the page is Keycloak's own.

  Deployed by the playbook (roles/keycloak/tasks/theme.yml); edit it there.
-->
<#import "template.ftl" as layout>
<#import "field.ftl" as field>
<#import "buttons.ftl" as buttons>
<@layout.registrationLayout displayInfo=true displayMessage=!messagesPerField.existsError('username'); section>
    <#if section = "header">
        ${msg("emailForgotTitle")}
    <#elseif section = "form">
        <form id="kc-reset-password-form" class="${properties.kcFormClass!}" action="${url.loginAction}" method="post">
            <#assign label>
                <#if !realm.loginWithEmailAllowed>${msg("username")}<#elseif !realm.registrationEmailAsUsername>${msg("usernameOrEmail")}<#else>${msg("email")}</#if>
            </#assign>
            <@field.input name="username" label=label value=auth.attemptedUsername!'' autofocus=true />

            <@buttons.actionGroup>
              <@buttons.button id="kc-form-buttons" label="doSubmit"/>
              <#if properties.antaresAppUrl?has_content>
              <@buttons.buttonLink id="antares-back-to-login" href=properties.antaresAppUrl label="backToLogin"/>
              <#else>
              <@buttons.buttonLink href=url.loginUrl label="backToLogin"/>
              </#if>
            </@buttons.actionGroup>

        </form>
    <#elseif section = "info" >
        <span class="${properties.kcLoginMainFooterHelperText!}">
            <#if realm.duplicateEmailsAllowed>
                ${msg("emailInstructionUsername")}
            <#else>
                ${msg("emailInstruction")}
            </#if>
        </span>
    </#if>
</@layout.registrationLayout>
