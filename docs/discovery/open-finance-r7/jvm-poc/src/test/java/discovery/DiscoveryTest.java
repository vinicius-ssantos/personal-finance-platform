package discovery;

import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.DriverManager;
import java.util.Map;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.SpringBootConfiguration;
import org.springframework.boot.autoconfigure.EnableAutoConfiguration;
import org.springframework.context.ConfigurableApplicationContext;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.dao.DataAccessException;
import org.testcontainers.postgresql.PostgreSQLContainer;
import com.github.dockerjava.api.model.ExposedPort;
import com.github.dockerjava.api.model.PortBinding;
import com.github.dockerjava.api.model.Ports;
import static org.junit.jupiter.api.Assertions.*;

class DiscoveryTest {
  @SpringBootConfiguration
  @EnableAutoConfiguration
  static class App {}

  private void run(String source, boolean finance) throws Exception {
    try (var pg = new PostgreSQLContainer("postgres:17.10-alpine")
        .withDatabaseName("discovery")
        .withUsername("discovery")
        .withPassword(UUID.randomUUID().toString())
        .withReuse(false)
        .withCreateContainerCmdModifier(cmd -> cmd.getHostConfig().withPortBindings(
            new PortBinding(Ports.Binding.bindIpAndPort("127.0.0.1", 0), new ExposedPort(5432))))) {
      pg.start();
      var bindings = pg.getContainerInfo().getNetworkSettings().getPorts().getBindings().get(new ExposedPort(5432));
      assertNotNull(bindings);
      for (var binding : bindings) assertEquals("127.0.0.1", binding.getHostIp(), "loopback only");
      var app = new SpringApplication(App.class);
      app.setDefaultProperties(Map.of("spring.main.web-application-type","none",
          "spring.datasource.url",pg.getJdbcUrl(),"spring.datasource.username",pg.getUsername(),
          "spring.datasource.password",pg.getPassword(),"spring.main.banner-mode","off"));
      try (ConfigurableApplicationContext ctx = app.run()) {
        JdbcTemplate jdbc = ctx.getBean(JdbcTemplate.class);
        TransactionTemplate tx = new TransactionTemplate(ctx.getBean(PlatformTransactionManager.class));
        // The scripts contain dollar-quoted functions; send the whole source to PostgreSQL.
        try (var connection = DriverManager.getConnection(pg.getJdbcUrl(),pg.getUsername(),pg.getPassword());
             var stmt = connection.createStatement()) {
          stmt.execute(Files.readString(Path.of(source)));
        }
        if (finance) {
          assertEquals("REVOKED",jdbc.queryForObject("SELECT health FROM probe.source WHERE id='s'",String.class));
          assertEquals(1L,jdbc.queryForObject("SELECT generation FROM probe.source WHERE id='s'",Long.class));
          tx.executeWithoutResult(s -> {
            jdbc.execute("SET LOCAL ROLE r6_ingest");
            assertEquals("REVOKED",jdbc.queryForObject("SELECT probe.publish('pending')",String.class));
            assertThrows(DataAccessException.class, () -> jdbc.execute("DELETE FROM probe.snapshot"));
            s.setRollbackOnly();
          });
          tx.executeWithoutResult(s -> {
            jdbc.execute("SET LOCAL ROLE r6_ingest");
            assertEquals("COMMITTED",jdbc.queryForObject("SELECT probe.publish('race-b')",String.class));
            s.setRollbackOnly();
          });
          assertEquals(0L,jdbc.queryForObject("SELECT generation FROM probe.source WHERE id='race'",Long.class));
        } else {
          assertEquals(0L,jdbc.queryForObject("SELECT remaining FROM probe.outstanding WHERE id='i1'",Long.class));
          tx.executeWithoutResult(s -> {
            jdbc.execute("SET LOCAL ROLE r6_allocate");
            assertEquals("ALLOCATED",jdbc.queryForObject("SELECT probe.allocate('jvm','c3','i3',50)",String.class));
            s.setRollbackOnly();
          });
          assertEquals(0L,jdbc.queryForObject("SELECT count(*) FROM probe.allocation WHERE id='jvm'",Long.class));
          tx.executeWithoutResult(s -> {
            jdbc.execute("SET LOCAL ROLE r6_allocate");
            assertThrows(DataAccessException.class, () -> jdbc.execute("UPDATE probe.invoice SET fiscal_state='CANCELLED'"));
            s.setRollbackOnly();
          });
          assertTrue(jdbc.queryForObject("SELECT bool_and(fiscal_state='AUTHORIZED') FROM probe.invoice",Boolean.class));
        }
      }
    }
  }
  @Test void financeRollbackAndRoles() throws Exception { run("finance.sql",true); }
  @Test void fiscalRollbackAndRoles() throws Exception { run("fiscal.sql",false); }
}
